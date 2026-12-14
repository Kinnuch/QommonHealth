#!/usr/bin/env python3
"""Create and verify signed Sparkle feeds. Sign on the release PC, never in CI.

Run 'init' once as the Windows account responsible for signing. Put the DMG
on the dedicated distribution branch and check its immutable revision, then run:
    python scripts/mac-update.py publish path/to/package.dmg --version 1.3.0 --build 4 --mirror-sha <commit> --notes "本次更新说明"
Attach the adjacent appcast.xml and the same DMG to the matching GitHub release.
Publish the release, then commit updates/appcast.xml. The signing key lives
outside the repository and is encrypted with current-user Windows DPAPI.
"""
import argparse
import base64
import datetime
import email.utils
import hashlib
import os
import re
import tempfile
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

ROOT = Path(__file__).resolve().parents[1]
PUBLIC = ROOT / "updates" / "ed25519.pub"
FEED = PUBLIC.with_name("appcast.xml")
FEED_URL = "https://raw.githubusercontent.com/Kinnuch/QommonHealth/main/updates/appcast.xml"
RELEASES = "https://github.com/Kinnuch/QommonHealth/releases"
RAW = "https://raw.githubusercontent.com/Kinnuch/QommonHealth"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
TRAILER = re.compile(rb"<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/=]+)\nlength: (\d+)\n-->\n\Z")
ET.register_namespace("sparkle", NS)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def encoded(value):
    return base64.b64encode(value).decode("ascii")


def signing_key(create=False):
    import win32crypt

    location = Path(os.environ["LOCALAPPDATA"]) / "QommonHealth" / "ReleaseKeys" / "sparkle-ed25519.dpapi"
    if not location.exists():
        require(create and not PUBLIC.exists() and not FEED.exists(),
                "Signing key missing. Use the original Windows signing account.")
        key = Ed25519PrivateKey.generate()
        seed = key.private_bytes(serialization.Encoding.Raw, serialization.PrivateFormat.Raw,
                                 serialization.NoEncryption())
        encrypted = win32crypt.CryptProtectData(seed, "QommonHealth Mac updates", None, None, None, 1)
        location.parent.mkdir(parents=True, exist_ok=True)
        with location.open("xb") as stream:
            stream.write(encrypted)
    seed = win32crypt.CryptUnprotectData(location.read_bytes(), None, None, None, 1)[1]
    key = Ed25519PrivateKey.from_private_bytes(seed)
    public = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    if create and not PUBLIC.exists():
        PUBLIC.parent.mkdir(parents=True, exist_ok=True)
        with PUBLIC.open("xb") as stream:
            stream.write((encoded(public) + "\n").encode("ascii"))
    require(PUBLIC.read_text().strip() == encoded(public), "Signing account does not match the embedded key")
    return key


def signed_feed(key, release=None):
    root = ET.Element("rss", version="2.0")
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "QommonHealth"
    ET.SubElement(channel, "link").text = RELEASES
    ET.SubElement(channel, "language").text = "zh-cn"
    if release:
        version, build, url, archive, notes = release
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, "title").text = "QommonHealth " + version
        ET.SubElement(item, "pubDate").text = email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc))
        ET.SubElement(item, "description", {"format": "plain-text"}).text = notes
        for field, text in [("version", str(build)), ("shortVersionString", version),
                            ("minimumSystemVersion", "12.0.0")]:
            ET.SubElement(item, ET.QName(NS, field)).text = text
        ET.SubElement(item, "enclosure", {
            "url": url, "type": "application/octet-stream", "length": str(len(archive)),
            ET.QName(NS, "edSignature"): encoded(key.sign(archive))
        })
    ET.indent(root)
    content = ET.tostring(root, encoding="UTF-8", xml_declaration=True) + b"\n"
    signature = encoded(key.sign(content))
    return content + f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(content)}\n-->\n".encode("ascii")


def read_feed(data):
    trailer = TRAILER.search(data)
    require(trailer and trailer.start() == int(trailer[2]), "Invalid feed signature block")
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(PUBLIC.read_bytes().strip(), validate=True))
    key.verify(base64.b64decode(trailer[1], validate=True), data[:trailer.start()])
    channel = ET.fromstring(data).find("channel")
    require(channel is not None and channel.findtext("title") == "QommonHealth", "Invalid appcast")
    return key, channel.find("item")


def download(url, limit):
    request = urllib.request.Request(url, headers={"User-Agent": "QommonHealth-release-check"})
    with urllib.request.urlopen(request, timeout=75) as response:
        require(response.geturl().startswith("https://"), "Expected HTTPS")
        data = response.read(limit + 1)
        require(len(data) <= limit, "Unexpected download size")
        return data


def verify(data, archive_path=None, online=False):
    key, item = read_feed(data)
    if item is None:
        require(archive_path is None, "Empty feed does not advertise a package")
        print("Verified signed appcast. No Mac releases advertised yet.")
        return 0
    enclosure = item.find("enclosure")
    url = enclosure.attrib["url"]
    version = item.findtext(f"{{{NS}}}shortVersionString")
    name = f"QommonHealth-{version}-macOS-Monterey-universal.dmg"
    official = f"{RELEASES}/download/v{version}/{name}"
    mirrored = re.fullmatch(re.escape(RAW) + r"/[0-9a-f]{40}/" + re.escape(name), url)
    require(url == official or mirrored, "Unexpected release origin")
    size = int(enclosure.attrib["length"])
    require(0 < size <= 512 * 1024 * 1024, "Unexpected package size")
    if online:
        archive = download(url, size)
    else:
        require(archive_path is not None, "Supply --dmg or use --online to verify the package")
        archive = archive_path.read_bytes()
    require(len(archive) == size, "Incorrect package length")
    signature = base64.b64decode(enclosure.attrib[f"{{{NS}}}edSignature"], validate=True)
    key.verify(signature, archive)
    build = int(item.findtext(f"{{{NS}}}version"))
    print(f"Verified signed feed and DMG. Build {build}, SHA-256 {hashlib.sha256(archive).hexdigest()}")
    return build


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("init")
    publish = commands.add_parser("publish")
    publish.add_argument("dmg", type=Path)
    publish.add_argument("--version", required=True)
    publish.add_argument("--build", type=int, required=True)
    publish.add_argument("--notes", required=True)
    publish.add_argument("--mirror-sha", required=True)
    check = commands.add_parser("verify")
    check.add_argument("--fallback", action="store_true")
    source = check.add_mutually_exclusive_group()
    source.add_argument("--online", action="store_true")
    source.add_argument("--dmg", type=Path)
    args = parser.parse_args()
    if args.command == "init":
        key = signing_key(create=True)
        if not FEED.exists():
            with FEED.open("xb") as stream:
                stream.write(signed_feed(key))
        read_feed(FEED.read_bytes())
        print("Public key and signed feed verified")
    elif args.command == "verify":
        address = RELEASES + "/latest/download/appcast.xml" if args.fallback else FEED_URL
        require(not args.fallback or args.online or args.dmg, "Supply --online or --dmg when using --fallback")
        if args.online:
            data = download(address, 1_048_576)
        else:
            data = (args.dmg.with_name("appcast.xml") if args.fallback else FEED).read_bytes()
        verify(data, args.dmg, args.online)
    elif args.command == "publish":
        require(re.fullmatch(r"\d+\.\d+\.\d+", args.version), "Use a stable three-part version")
        require(args.dmg.name == f"QommonHealth-{args.version}-macOS-Monterey-universal.dmg",
                "Unexpected package name or version")
        key = signing_key()
        _, previous = read_feed(FEED.read_bytes())
        old_build = int(previous.findtext(f"{{{NS}}}version")) if previous is not None else 0
        require(args.build > old_build, "Increase CFBundleVersion before publishing")
        archive = args.dmg.read_bytes()
        require(archive[-512:-508] == b"koly", "Expected a UDIF disk image")
        require(re.fullmatch("[0-9a-f]{40}", args.mirror_sha), "Expected an immutable Git commit")
        mirror = f"{RAW}/{args.mirror_sha}/{args.dmg.name}"
        # Check the exact file bound to the immutable mirror revision. Git's blob ID
        # covers length and every byte, even on a host with unreliable large downloads.
        import json
        tree_url = f"https://api.github.com/repos/Kinnuch/QommonHealth/git/trees/{args.mirror_sha}"
        tree = json.loads(download(tree_url, 1_048_576))
        entry = next((f for f in tree["tree"] if f["path"] == args.dmg.name), None)
        oid = hashlib.sha1(b"blob " + str(len(archive)).encode("ascii") + b"\x00" + archive).hexdigest()
        require(entry and entry["type"] == "blob" and entry["size"] == len(archive)
                and entry["sha"] == oid, "Mirror differs from the verified DMG")
        release = f"{RELEASES}/download/v{args.version}/{args.dmg.name}"
        data = signed_feed(key, (args.version, args.build, mirror, archive, args.notes))
        fallback = signed_feed(key, (args.version, args.build, release, archive, args.notes))
        verify(data, args.dmg)
        verify(fallback, args.dmg)
        args.dmg.with_name("appcast.xml").write_bytes(fallback)
        with tempfile.NamedTemporaryFile(dir=FEED.parent, delete=False) as stream:
            stream.write(data)
        os.replace(stream.name, FEED)


if __name__ == "__main__":
    main()
