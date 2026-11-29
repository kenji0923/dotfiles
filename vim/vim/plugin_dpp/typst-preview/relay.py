#!/usr/bin/env python3
"""Serve one Tinymist preview with slide navigation; exit when Neovim closes stdin."""

import argparse
import asyncio
import errno
import ipaddress
import json
from pathlib import Path
import socket
import sys

from aiohttp import ClientError, ClientSession, ClientTimeout, WSMsgType, web
from yarl import URL


ASSETS = Path(__file__).resolve().parent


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
    def __init__(self, client, backend, origin, slide):
        self.client = client
        self.backend = backend
        self.origin = origin
        self.slide = slide
        self.outline = b'{"items":[]}'
        self.revision = 0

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
                tasks = [asyncio.create_task(forward_messages(browser, upstream)),
                         asyncio.create_task(forward_messages(upstream, browser))]
                try:
                    await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                finally:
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
        if self.slide:
            tags = ('<script defer src="/navigation.js"></script>'
                    '<link rel="stylesheet" href="/navigation.css">')
            html = html.replace("</head>", tags + "</head>", 1)
        return web.Response(text=html, content_type="text/html", headers={"Cache-Control": "no-store"})

    async def get_outline(self, request):
        headers = {"ETag": f'"{self.revision}"', "Cache-Control": "no-cache"}
        if request.headers.get("If-None-Match") == headers["ETag"]:
            raise web.HTTPNotModified(headers=headers)
        return web.Response(body=self.outline, content_type="application/json", headers=headers)

    async def read_outline(self):
        reader = asyncio.StreamReader(limit=8 * 1024 * 1024)
        transport, _ = await asyncio.get_running_loop().connect_read_pipe(
            lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
        try:
            async for line in reader:
                try:
                    update = json.loads(line)
                    if not isinstance(update, dict) or not isinstance(update.get("items"), list):
                        continue
                    body = json.dumps({"items": update["items"]}, ensure_ascii=False).encode()
                except (ValueError, UnicodeError):
                    continue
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
            preview = Preview(client, args.backend, origin, args.mode == "slide")
            app = web.Application(middlewares=[check_host])
            app.router.add_get("/", preview.root)
            if preview.slide:
                app.router.add_get("/outline", preview.get_outline)
                for name in ("navigation.js", "navigation.css"):
                    app.router.add_get("/" + name, navigation_asset)
            runner = web.AppRunner(app, access_log=None, shutdown_timeout=1)
            await runner.setup()
            try:
                await web.SockSite(runner, sock).start()
                print(origin, flush=True)
                await preview.read_outline()
            finally:
                await runner.cleanup()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("backend", type=loopback_backend)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--mode", choices=("document", "slide"), required=True)
    args = parser.parse_args()
    if not 0 <= args.port < 65536:
        parser.error("port must be between 0 and 65535")
    asyncio.run(serve(args))


if __name__ == "__main__":
    main()
