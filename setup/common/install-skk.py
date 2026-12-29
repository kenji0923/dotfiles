"""Install skkeleton dictionaries without changing existing dictionaries or sync links."""
import argparse
import hashlib
from pathlib import Path
import tempfile
from urllib.request import urlopen

REV = "0a164e6b990c5eb5b59eb7d8789f08865dc2f644"
SHA256 = {
    "L": "c791f578d1b4040fce282db29bc22b2cc7ea46f83e269fab2e0fa779e2967e40",
    "fullname": "b034502fe69b91aee8e68d93d82558136856ec6a4d8f2e92d153a6284363a8b3",
    "geo": "02499290a221703678e0bd07803980b6bcf8481149dc1f982f7ab512b327d078",
    "jinmei": "4da9ae6277170f9a3a493cfa1b529442a97585b648dddb0e6c4e4090f32c8224",
    "propernoun": "1522693c2c7a009e159aed06c4d1d5ed07c7616903a53a947f505e96cc9db428",
    "station": "000708bf1b678c4b5365ebfa0415bfe72d29c0d7cdcca908880d2207fe4c34be",
}


def missing(path):
    if path.is_file():
        return False
    if path.exists() or path.is_symlink():
        raise OSError(f"Cannot use dictionary path: {path}")
    return True


def needs_conversion(source):
    with source.open("rb") as f:
        return b"coding: euc-jis-2004" in f.readline()


def install(root, dry_run):
    pending = []
    for name, digest in SHA256.items():
        path = root / ("SKK-JISYO." + name)
        if missing(path):
            pending.append((path, digest))
    user = root / "user_dict" / "skk-jisyo_skkeleton.utf8"
    create_user = missing(user)
    for path, _ in pending:
        print(f"Download: {path}")
    if create_user:
        print(f"Create: {user}")
    source = root / "SKK-JISYO.fullname"
    utf8 = root / "SKK-JISYO.fullname.utf8"
    if dry_run:
        if missing(utf8) and (missing(source) or needs_conversion(source)):
            print(f"Convert: {source} -> {utf8}")
        return

    root.mkdir(parents=True, exist_ok=True)
    if pending:
        with tempfile.TemporaryDirectory(dir=root) as tmp:
            for path, digest in pending:
                url = f"https://raw.githubusercontent.com/skk-dev/dict/{REV}/{path.name}"
                with urlopen(url, timeout=45) as response:
                    data = response.read()
                if hashlib.sha256(data).hexdigest() != digest:
                    raise ValueError(f"SHA256 mismatch: {url}")
                (Path(tmp) / path.name).write_bytes(data)
            for path, _ in pending:
                if missing(path):
                    (Path(tmp) / path.name).rename(path)

    # CorvusSKK uses the original. skkeleton cannot auto-detect EUC-JIS-2004.
    if missing(utf8) and needs_conversion(source):
        text = source.read_text(encoding="euc_jis_2004")
        with utf8.open("x", encoding="utf-8", newline="\n") as f:
            f.write(text.replace("coding: euc-jis-2004", "coding: utf-8", 1))
    if create_user:
        user.parent.mkdir(parents=True, exist_ok=True)
        with user.open("xb") as f:
            f.write(b";; okuri-ari entries.\n;; okuri-nasi entries.\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--home", type=Path, default=Path.home())
    args = parser.parse_args()
    install(args.home / ".skk", args.dry_run)
