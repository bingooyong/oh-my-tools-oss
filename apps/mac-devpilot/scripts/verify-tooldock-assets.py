#!/usr/bin/env python3
"""Verify that the ToolDock resource directory contains only built web files."""

import argparse
from html.parser import HTMLParser
from pathlib import Path
import re
import shutil
from urllib.parse import unquote, urlsplit


PUBLIC_FILES = {
    "android-chrome-192x192.png", "android-chrome-512x512.png",
    "apple-touch-icon.png", "banner.png", "browserconfig.xml", "favicon-16x16.png",
    "favicon-32x32.png", "favicon.ico", "humans.txt", "mstile-144x144.png",
    "mstile-150x150.png", "mstile-310x150.png", "mstile-310x310.png",
    "mstile-70x70.png", "robots.txt", "safari-pinned-tab.svg",
}
BUILT_ASSET = re.compile(
    r"[^./][^/]*-[A-Za-z0-9_-]{8}\.(?:css|gif|ico|jpe?g|js|json|png|svg|ttf|wasm|webp|woff2?)"
)


class EntryPoint(HTMLParser):
    def __init__(self):
        super().__init__()
        self.module_sources = []
        self.asset_links = []

    def handle_starttag(self, tag, attributes):
        attrs = dict(attributes)
        if tag == "script" and "src" in attrs:
            self.asset_links.append(attrs["src"])
            if attrs.get("type") == "module":
                self.module_sources.append(attrs["src"])
        if tag == "link":
            relation = attrs.get("rel", "")
            if relation == "manifest":
                raise ValueError("Unexpected PWA manifest in bundled ToolDock")
            if relation in {"stylesheet", "modulepreload", "preload"}:
                self.asset_links.append(attrs["href"])


def verify(directory, *, require_public=True):
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError("Expected the built ToolDock resource directory")

    allowed = PUBLIC_FILES | {"index.html", "assets"}
    entries = list(directory.iterdir())
    if require_public and not PUBLIC_FILES.issubset(path.name for path in entries):
        raise ValueError("Missing bundled ToolDock public files")
    for path in entries:
        if path.name not in allowed or path.is_symlink():
            raise ValueError(f"Unexpected ToolDock resource: {path.name}")
        if path.name != "assets" and not path.is_file():
            raise ValueError(f"Expected a regular ToolDock resource: {path.name}")

    assets = directory / "assets"
    if not assets.is_dir():
        raise ValueError("Missing compiled ToolDock assets")
    for path in assets.iterdir():
        if path.is_symlink() or not path.is_file() or not BUILT_ASSET.fullmatch(path.name):
            raise ValueError(f"Unexpected compiled ToolDock resource: {path.name}")
        if path.suffix == ".js" and "serviceWorker.register(" in path.read_text():
            raise ValueError(f"Unexpected service worker registration in {path.name}")

    entry_point = EntryPoint()
    entry_point.feed((directory / "index.html").read_text())
    if not entry_point.module_sources:
        raise ValueError("Missing ToolDock entry module")
    for reference in entry_point.asset_links:
        url = urlsplit(reference)
        path = unquote(url.path)
        if url.scheme or url.netloc or not path.startswith("/assets/"):
            raise ValueError(f"Expected a root-relative ToolDock asset: {reference}")
        asset_name = path.removeprefix("/assets/")
        if not BUILT_ASSET.fullmatch(asset_name) or not (assets / asset_name).is_file():
            raise ValueError(f"Missing compiled ToolDock asset: {reference}")


def copy_public(source, destination):
    if source.is_symlink() or not source.is_dir():
        raise ValueError("Expected the web public directory")
    for name in sorted(PUBLIC_FILES):
        path = source / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Expected a regular ToolDock public file: {name}")
        shutil.copyfile(path, destination / name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--copy-public-from", type=Path)
    args = parser.parse_args()
    try:
        verify(args.directory, require_public=args.copy_public_from is None)
        if args.copy_public_from:
            copy_public(args.copy_public_from, args.directory)
    except (OSError, ValueError) as error:
        parser.exit(1, f"ToolDock resources: {error}\n")
    print(f"Verified bundled ToolDock resources at {args.directory}")


if __name__ == "__main__":
    main()
