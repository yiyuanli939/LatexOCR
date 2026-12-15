"""Build a signed single-version Sparkle feed for one notarized GitHub ZIP."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parent.parent
IDENTIFIER = "org.latexocr.LatexOCR"
REPO = "yiyuanli939/LatexOCR"
NAMESPACE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def run(*args):
    subprocess.run(args, check=True)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def verify(public_key, feed, archive, signature, work):
    # Sparkle signs everything before the trailing signature comment.
    # Check against the actual app's trust anchor, without Keychain access.
    content, marker, block = feed.read_bytes().rpartition(b"<!-- sparkle-signatures:\n")
    match = re.fullmatch(rb"edSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\n?", block)
    require(marker and match and int(match[2]) == len(content), "Invalid signed feed length or trailer.")
    payload = Path(work) / "signed-content"
    payload.write_bytes(content)
    subprocess.run(["xcrun", "swift", "-", public_key, str(payload), match[1].decode(),
                    str(archive), signature], text=True, check=True, input="""
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard let keyBytes = Data(base64Encoded: args[1]) else { exit(1) }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyBytes)
for index in [2, 4] {
    let content = try Data(contentsOf: URL(fileURLWithPath: args[index]))
    guard let signature = Data(base64Encoded: args[index + 1]),
          key.isValidSignature(signature, for: content) else {
        print("Invalid Ed25519 signature for", args[index])
        exit(1)
    }
}
""")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("--verify-feed", type=Path,
                        help="Check an existing feed and ZIP without signing or accessing the Keychain.")
    parser.add_argument("--bin", type=Path, default=Path.home() /
                        "Library/Developer/Xcode/DerivedData/LatexOCR-local/SourcePackages/artifacts/sparkle/Sparkle/bin")
    args = parser.parse_args()
    tools = args.bin.resolve()
    archive = args.zip.resolve(strict=True)
    require(archive.is_file() and archive.suffix == ".zip", "Provide a packaged ZIP.")
    with TemporaryDirectory(prefix="LatexOCR-feed-") as work:
        source = Path(work) / "archives"
        source.mkdir()
        local = source / archive.name
        shutil.copyfile(archive, local)
        run("ditto", "-x", "-k", local, work + "/unpacked")
        app = Path(work) / "unpacked/LatexOCR.app"
        run("codesign", "--verify", "--strict", "--deep", app)
        run("xcrun", "stapler", "validate", app)
        run("spctl", "--assess", "--type", "execute", app)
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        version = info["CFBundleShortVersionString"]
        build = info["CFBundleVersion"]
        require(info["CFBundleIdentifier"] == IDENTIFIER, "Unexpected bundle ID.")
        require(local.name == f"LatexOCR-{version}-macOS-arm64.zip", "ZIP and app version differ.")
        require(info["SUFeedURL"] == f"https://raw.githubusercontent.com/{REPO}/main/appcast.xml",
                "Unexpected feed URL.")
        prefix = f"https://github.com/{REPO}/releases/download/v{version}/"
        if args.verify_feed:
            feed = args.verify_feed
        else:
            run(tools / "generate_appcast", "--account", IDENTIFIER, "--maximum-deltas", "0",
                "--download-url-prefix", prefix, source)
            feed = source / "appcast.xml"
        channel = ElementTree.parse(feed).find("channel")
        require(channel.findtext(NAMESPACE + "bundleIdentifier") == IDENTIFIER,
                "Unexpected feed bundle identifier.")
        items = channel.findall("item")
        require(len(items) == 1 and items[0].findtext(NAMESPACE + "version") == build and
                items[0].findtext(NAMESPACE + "shortVersionString") == version, "Incorrect feed version.")
        enclosure = items[0].find("enclosure")
        require(enclosure.get("url") == prefix + archive.name, "Incorrect download URL.")
        require(int(enclosure.get("length")) == archive.stat().st_size, "Incorrect archive size.")
        signature = enclosure.attrib[NAMESPACE + "edSignature"]
        verify(info["SUPublicEDKey"], feed, local, signature, work)
        print(f"Verified feed and ZIP for {version} ({build})")
        if args.verify_feed:
            return
        # Preserve exact signed bytes, including the XML signature comment.
        with TemporaryDirectory(dir=ROOT) as staging:
            candidate = Path(staging) / "appcast.xml"
            shutil.copyfile(feed, candidate)
            os.replace(candidate, ROOT / "appcast.xml")


if __name__ == "__main__":
    main()
