#!/usr/bin/env python3
"""Run the hosted suite with a signed loopback feed and a disposable test key."""
import functools
import http.server
import os
from pathlib import Path
import subprocess
import tempfile
import threading


ROOT = Path(__file__).resolve().parents[1]
DERIVED = Path(os.environ.get("NFBROWSER_DERIVED_DATA", ROOT / ".build/DerivedData")).resolve()
SIGNER = DERIVED / "SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
ARCHIVE = "NFBrowser-999.1.2.zip"


def fixtures(folder, port):
    # The signing key stays outside the directory served on loopback.
    public = folder / "public"
    seed = folder / "fixture.seed"
    public_key = subprocess.check_output(
        ["swift", "-e", """
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: "fixture.seed"),
                                                     options: .withoutOverwriting)
print(key.publicKey.rawRepresentation.base64EncodedString())
"""],
        cwd=folder, text=True,
    ).strip()
    signer = [SIGNER, "--ed-key-file", seed]
    archive = public / ARCHIVE
    content = b"Inert signature test fixture"
    archive.write_bytes(content)
    signature = subprocess.check_output([*signer, "-p", archive], text=True).strip()
    archive.write_bytes(b"x" + content[1:])

    for name, build in [("stale", 1), ("valid", 999001), ("foreign", 999002)]:
        origin = "https://example.invalid" if name == "foreign" else f"http://127.0.0.1:{port}"
        feed = public / (name + ".xml")
        feed.write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel><title>NF Browser</title><item>
    <title>NF Browser 999.1.2</title>
    <description>Verified test release.</description>
    <sparkle:version>{build}</sparkle:version>
    <sparkle:shortVersionString>999.1.2</sparkle:shortVersionString>
    <sparkle:minimumSystemVersion>15.4</sparkle:minimumSystemVersion>
    <enclosure url="{origin}/{ARCHIVE}" length="{len(content)}"
        type="application/octet-stream" sparkle:edSignature="{signature}" />
  </item></channel>
</rss>
""")
        subprocess.run([*signer, feed], check=True)
        subprocess.run([*signer, "--verify", feed], check=True)
    seed.unlink()
    valid = (public / "valid.xml").read_bytes()
    tampered = valid.replace(b"Verified test release.", b"Modified test release.")
    if tampered == valid:
        raise RuntimeError("No test description to alter")
    (public / "tampered.xml").write_bytes(tampered)
    return public_key


def main():
    if not SIGNER.is_file():
        raise SystemExit("Run ./scripts/test.sh first to resolve the pinned Sparkle tools.")
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="nfbrowser-updates-") as directory:
        folder = Path(directory)
        public = folder / "public"
        public.mkdir()
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(public))
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            port = server.server_port
            public_key = fixtures(folder, port)
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                env = dict(os.environ, TEST_RUNNER_NFBROWSER_UPDATE_PREVIEW_PORT=str(port),
                           TEST_RUNNER_NF_UPDATE_FIXTURE_DIR=str(public))
                subprocess.run(
                    ["./scripts/test.sh", "NF_UPDATE_PUBLIC_KEY=" + public_key],
                    cwd=ROOT, env=env, check=True,
                )
                if not (public / "passed").exists():
                    raise SystemExit("The signed update test did not run.")
            finally:
                server.shutdown()
                worker.join()


if __name__ == "__main__":
    main()
