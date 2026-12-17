#!/usr/bin/env python3
"""Serve one Tinymist preview with page navigation; exit when Neovim closes stdin."""

import argparse
import asyncio
from contextlib import contextmanager
import errno
import fcntl
from html import escape
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import stat
import sys
import tempfile

from aiohttp import ClientError, ClientSession, ClientTimeout, WSMsgType, web
from yarl import URL


ASSETS = Path(__file__).resolve().parent


def private_directory(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    return (stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid()
            and info.st_mode & 0o077 == 0)


def registry_directory():
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    if runtime.is_absolute() and private_directory(runtime):
        directory = runtime / "typst-preview"
    else:
        directory = Path("/tmp") / f"typst-preview-{os.getuid()}"
    directory.mkdir(mode=0o700, exist_ok=True)
    if not private_directory(directory):
        raise PermissionError(f"Preview registry must be a private directory: {directory}")
    return directory


@contextmanager
def register_preview(directory, host, port, title, mode):
    # Publish the finished record while holding an exclusive lifetime lock.
    # One slot per host/port bounds leftovers even when a relay is killed.
    path = directory / f"{host.encode().hex()}-{port}.json"
    with tempfile.NamedTemporaryFile(mode="w", dir=directory, delete=False) as record:
        staging = Path(record.name)
        try:
            fcntl.flock(record, fcntl.LOCK_EX)
            def publish_title(name):
                record.seek(0)
                json.dump(dict(host=host, port=port, title=name, mode=mode), record)
                record.truncate()
                record.flush()

            publish_title(title)
            staging.replace(path)
            try:
                yield publish_title
            finally:
                path.unlink(missing_ok=True)
        finally:
            staging.unlink(missing_ok=True)


def live_previews(directory, host):
    previews = []
    for path in directory.glob(f"{host.encode().hex()}-*.json"):
        try:
            with path.open() as record:
                try:
                    fcntl.flock(record, fcntl.LOCK_SH | fcntl.LOCK_NB)
                except BlockingIOError:
                    entry = json.load(record)
                    if entry["host"] == host:
                        previews.append({key: entry[key] for key in ("port", "title", "mode")})
                # An unlocked record belongs to a relay that has exited.
        except (FileNotFoundError, ValueError, KeyError):
            continue
    return sorted(previews, key=lambda entry: entry["port"])


def loopback_backend(value):
    try:
        url = URL(value)
        if (url.scheme == "http" and ipaddress.ip_address(url.host).is_loopback
                and url.explicit_port and not url.user and not url.password
                and url.raw_path == "/" and not url.query_string and not url.fragment):
            return url
    except (TypeError, ValueError):
        pass
    raise argparse.ArgumentTypeError("expected a loopback URL such as http://127.0.0.1:43210")


def bind_listener(host, first_port):
    family = socket.AF_INET6 if ":" in host else socket.AF_INET
    for port in range(first_port, 65536):
        sock = socket.socket(family, socket.SOCK_STREAM)
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind((host, port))
            sock.listen()
            sock.setblocking(False)
            return sock
        except OSError as exc:
            sock.close()
            if exc.errno != errno.EADDRINUSE:
                raise
    raise OSError("no available preview port")


async def forward_messages(source, destination):
    async for message in source:
        if message.type == WSMsgType.BINARY:
            await destination.send_bytes(message.data)
        elif message.type == WSMsgType.TEXT:
            await destination.send_str(message.data)


class Preview:
    def __init__(self, client, backend, origin, title):
        self.client = client
        self.backend = backend
        self.origin = origin
        self.title = title
        self.items = []
        self.outline = self.encode_outline()
        self.revision = 0
        self.upstreams = set()

    def encode_outline(self):
        return json.dumps({"items": self.items, "title": self.title},
                          ensure_ascii=False).encode()

    async def root(self, request):
        browser = web.WebSocketResponse(max_msg_size=0)
        if browser.can_prepare(request).ok:
            if request.headers.get("Origin") != self.origin:
                raise web.HTTPForbidden(text="Invalid preview origin")
            try:
                upstream = await self.client.ws_connect(
                    self.backend, origin=str(self.backend.origin()), max_msg_size=0)
            except (ClientError, OSError) as exc:
                raise web.HTTPBadGateway(text="Preview is unavailable") from exc
            async with upstream:
                await browser.prepare(request)
                self.upstreams.add(upstream)
                tasks = [asyncio.create_task(forward_messages(browser, upstream)),
                         asyncio.create_task(forward_messages(upstream, browser))]
                try:
                    await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                finally:
                    self.upstreams.discard(upstream)
                    for task in tasks:
                        task.cancel()
                    await asyncio.gather(*tasks, return_exceptions=True)
                    await browser.close()
            return browser

        try:
            async with self.client.get(self.backend, allow_redirects=False) as upstream:
                if upstream.status != 200:
                    raise web.HTTPBadGateway(text="Preview is unavailable")
                html = await upstream.text()
        except (ClientError, OSError) as exc:
            raise web.HTTPBadGateway(text="Preview is unavailable") from exc
        # Guard Tinymist's source-mapping handler itself so ordinary document
        # links and the browser's other click handlers still receive clicks.
        handler = "const sourceMappingHandler = docRoot.sourceMappingHandler = async (event) => {"
        html = html.replace(handler, handler + "\n    if (!event.ctrlKey || event.button !== 0) return;", 1)
        # These are Tinymist's page-navigation and zoom keyboard handlers.
        keyboard_handlers = (
            ('window.addEventListener("keydown", (e) => {', "e"),
            ("const keydownEventHandler = (event) => {", "event"),
        )
        tags = ('<script defer src="/navigation.js"></script>'
                '<link rel="stylesheet" href="/navigation.css">')
        if all(signature in html for signature, _ in keyboard_handlers):
            for signature, event in keyboard_handlers:
                guard = ('if (document.documentElement.dataset.typstShortcuts !== "on" '
                         f'|| {event}.defaultPrevented) return;')
                html = html.replace(signature, f"{signature}\n      {guard}", 1)
            tags += '<meta name="typst-shortcut-control" content="available">'
        html = re.sub(r"<title\b[^>]*>.*?</title>",
                      lambda _: f"<title>{escape(self.title)}</title>",
                      html, count=1, flags=re.IGNORECASE | re.DOTALL)
        html = html.replace("</head>", tags + "</head>", 1)
        return web.Response(text=html, content_type="text/html", headers={"Cache-Control": "no-store"})

    async def get_outline(self, request):
        headers = {"ETag": f'"{self.revision}"', "Cache-Control": "no-cache"}
        if request.headers.get("If-None-Match") == headers["ETag"]:
            raise web.HTTPNotModified(headers=headers)
        return web.Response(body=self.outline, content_type="application/json", headers=headers)

    async def read_updates(self, publish_title):
        reader = asyncio.StreamReader(limit=8 * 1024 * 1024)
        transport, _ = await asyncio.get_running_loop().connect_read_pipe(
            lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
        try:
            async for line in reader:
                try:
                    update = json.loads(line)
                except (ValueError, UnicodeError):
                    continue
                if not isinstance(update, dict):
                    continue
                if update.get("refresh") is True:
                    # Use the viewer's normal initial handshake to replace its
                    # incremental render without reloading the page or URL.
                    await asyncio.gather(*(ws.send_str("current") for ws in self.upstreams
                                           if not ws.closed), return_exceptions=True)
                    continue
                items = update.get("items")
                title = update.get("title")
                if isinstance(items, list):
                    self.items = items
                if isinstance(title, str) and title and title != self.title:
                    self.title = title
                    publish_title(title)
                body = self.encode_outline()
                if body != self.outline:
                    self.outline = body
                    self.revision += 1
        finally:
            transport.close()


async def navigation_asset(request):
    # Only the two fixed asset routes below are registered.
    return web.FileResponse(ASSETS / request.path[1:], headers={"Cache-Control": "no-cache"})


async def serve(args):
    with bind_listener(args.host, args.port) as sock:
        url = URL.build(scheme="http", host=args.host, port=sock.getsockname()[1])
        origin = str(url)

        @web.middleware
        async def check_host(request, handler):
            if request.headers.get("Host") != url.host_port_subcomponent:
                raise web.HTTPForbidden(text="Invalid preview host")
            return await handler(request)

        timeout = ClientTimeout(total=None, sock_connect=5)
        async with ClientSession(timeout=timeout) as client:
            preview = Preview(client, args.backend, origin, args.title)
            directory = registry_directory()

            async def get_previews(request):
                return web.json_response({"previews": live_previews(directory, args.host)},
                                         headers={"Cache-Control": "no-store"})

            app = web.Application(middlewares=[check_host])
            app.router.add_get("/", preview.root)
            app.router.add_get("/outline", preview.get_outline)
            app.router.add_get("/previews", get_previews)
            for name in ("navigation.js", "navigation.css"):
                app.router.add_get("/" + name, navigation_asset)
            runner = web.AppRunner(app, access_log=None, shutdown_timeout=1)
            await runner.setup()
            try:
                await web.SockSite(runner, sock).start()
                with register_preview(directory, args.host, url.port, args.title, args.mode) as publish_title:
                    print(origin, flush=True)
                    await preview.read_updates(publish_title)
            finally:
                await runner.cleanup()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("backend", type=loopback_backend)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--mode", choices=("document", "slide"))
    parser.add_argument("--title", default="Typst preview")
    args = parser.parse_args()
    if not 0 <= args.port < 65536:
        parser.error("port must be between 0 and 65535")
    asyncio.run(serve(args))


if __name__ == "__main__":
    main()
