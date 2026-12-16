#!/usr/bin/env python3
"""Regenerate THIRD-PARTY-NOTICES.md from the resolved Swift packages.

SwiftBot ships a signed, notarized app containing every one of these packages,
so their license and notice texts have to travel with it. Rather than hand-maintain
that file, this reads the pinned versions out of Package.resolved and the license
texts out of the SwiftPM checkouts, so a version bump is a re-run rather than a
copy-paste job.

The output is also bundled into the app and shown verbatim in the Acknowledgements
window, so it deliberately avoids HTML: it has to read as plain text, not just render
on GitHub.

Usage:
    python3 scripts/generate_third_party_notices.py [--checkouts PATH] [--check]

    --checkouts  SwiftPM checkouts directory. Defaults to the DerivedData location
                 for this project; resolve packages in Xcode at least once first.
    --check      Exit non-zero if the committed file is out of date, without
                 rewriting it. Intended for CI.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import subprocess
import sys
from datetime import date

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESOLVED = os.path.join(
    REPO_ROOT, "SwiftBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
)
OUTPUT = os.path.join(REPO_ROOT, "THIRD-PARTY-NOTICES.md")
CLOUDFLARED = os.path.join(REPO_ROOT, "Sources/SwiftBot/Resources/cloudflared")

# identity -> (display name, checkout directory, what SwiftBot uses it for)
PACKAGES = {
    "swift-argument-parser": ("Swift Argument Parser", "swift-argument-parser", "Resolved for the upstream Kokoro CLI only. Not linked into SwiftBot."),
    "cbor": ("CBOR", "cbor", "Resolved for the upstream Kokoro CLI only. Not linked into SwiftBot."),
    "kokoro-coreml": ("Kokoro Core ML", "kokoro-coreml", "Optional on-device Announcer speech synthesis in SwiftBotSpeech."),
    "swift-bart-g2p": ("Swift BART G2P", "swift-bart-g2p", "English pronunciation for Kokoro."),
    "swift-webauthn": ("Swift WebAuthn", "swift-webauthn", "Passkey registration and authentication verification."),
    "swiftcbor": ("SwiftCBOR", "SwiftCBOR", "CBOR decoding for WebAuthn authenticator data."),
    "swift-log": ("Swift Log", "swift-log", "Logging beneath Swift WebAuthn."),
    "sparkle": ("Sparkle", "Sparkle", "Signed automatic app updates."),
    "swiftsoup": ("SwiftSoup", "SwiftSoup", "HTML parsing for Patchy and WikiBridge."),
    "swiftbot-opus": ("swiftbot-opus", "swiftbot-opus", "Opus encode/decode for Discord voice."),
    "swift-nio": ("SwiftNIO", "swift-nio", "Networking for SwiftMesh cluster transport."),
    "swift-nio-ssl": ("SwiftNIO SSL", "swift-nio-ssl", "TLS for SwiftMesh cluster transport."),
    "swift-crypto": ("Swift Crypto", "swift-crypto", "Cryptographic primitives for mesh auth."),
    "swift-certificates": ("Swift Certificates", "swift-certificates", "X.509 handling for mesh TLS."),
    "swift-asn1": ("Swift ASN.1", "swift-asn1", "ASN.1 encoding beneath Swift Certificates."),
    "swift-markdown": ("Swift Markdown", "swift-markdown", "Release-note rendering."),
    "swift-cmark": ("swift-cmark", "swift-cmark", "CommonMark parser beneath Swift Markdown."),
    "swift-atomics": ("Swift Atomics", "swift-atomics", "Transitive dependency of SwiftNIO."),
    "swift-collections": ("Swift Collections", "swift-collections", "Transitive dependency of SwiftNIO."),
    "swift-system": ("Swift System", "swift-system", "Transitive dependency of SwiftNIO."),
    "libdave-swift": ("libdave-swift", "libdave-swift", "Discord DAVE end-to-end encrypted voice."),
    "ruru": ("Ruru", "ruru", "RuruClient, the client for the Ruru lease authority."),
}

LICENSE_FILENAMES = ("LICENSE.txt", "LICENSE", "LICENSE.md", "COPYING", "COPYING.txt", "UNLICENSE")
NOTICE_FILENAMES = ("NOTICE.txt", "NOTICE", "NOTICE.md")

APACHE_MARKER = "Apache License"

HEADER = """# Third-Party Notices

SwiftBot is distributed as a signed macOS application that uses the third-party packages listed below.
Build-only or unlinked packages are identified in their entries. Their license and notice texts are
reproduced here to satisfy the attribution terms those licenses require.

This file is generated — edit `scripts/generate_third_party_notices.py` and re-run it
rather than editing this file by hand. Package versions reflect the pins in
`SwiftBot.xcodeproj/.../Package.resolved` as of {generated}.

SwiftBot's own license is in [LICENSE](LICENSE).

## Contents

{toc}
"""

LIBDAVE_NOTE = """`libdave-swift` is maintained alongside SwiftBot and ships a prebuilt
`Dave.xcframework` compiled from Discord's libdave, mlspp, and OpenSSL/libcrypto.

Its own Swift source is MIT licensed. That license explicitly does not extend to the
bundled framework:

```
MIT License

Copyright (c) 2026 johnwatso

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

For historical builds without an inventory, the bundled framework's license status is unresolved.
The pinned framework now ships build metadata, an SPDX inventory and component license texts.
The following notices apply to this build.
"""


def libdave_notice(directory: str, revision: str) -> str:
    framework = os.path.join(directory, "Frameworks", "Dave.xcframework")
    parts = [LIBDAVE_NOTE, f"Component inventory at https://github.com/johnwatso/libdave-swift/blob/{revision}/THIRD_PARTY_NOTICES.md", ""]
    for filename in ("libdave-MIT.txt", "mlspp-BSD-2-Clause.txt", "nlohmann-json-MIT.txt", "OpenSSL-Apache-2.0.txt"):
        with open(os.path.join(framework, "Licenses", filename), encoding="utf-8") as handle:
            text = handle.read().strip()
        if not text:
            raise SystemExit(f"Empty native license {filename}")
        parts.extend([f"### {filename}", "", "```", text, "```", ""])
    return "\n".join(parts)


def read_first(directory: str, names: tuple[str, ...]) -> tuple[str, str] | None:
    """Returns (filename, contents) for the first of `names` that exists."""
    for name in names:
        path = os.path.join(directory, name)
        if os.path.isfile(path):
            with open(path, encoding="utf-8") as handle:
                return name, handle.read().strip()
    return None


def default_checkouts() -> str | None:
    pattern = os.path.expanduser(
        "~/Library/Developer/Xcode/DerivedData/SwiftBot-*/SourcePackages/checkouts"
    )
    matches = sorted(glob.glob(pattern), key=os.path.getmtime, reverse=True)
    return matches[0] if matches else None


def load_pins() -> dict[str, dict]:
    with open(RESOLVED, encoding="utf-8") as handle:
        data = json.load(handle)
    pins = data.get("pins") or data.get("object", {}).get("pins", [])
    result = {}
    for pin in pins:
        identity = pin.get("identity") or pin.get("package", "").lower()
        state = pin.get("state", {})
        result[identity] = {
            "revision": state["revision"],
            "version": state.get("version") or state.get("revision", "")[:8],
            "url": pin.get("location") or pin.get("repositoryURL", ""),
        }
    return result


def cloudflared_version() -> str:
    # Asks the bundled binary, so replacing it can't leave a stale version here.
    output = subprocess.run([CLOUDFLARED, "--version"], capture_output=True, text=True, check=True).stdout
    return output.split()[2]


def anchor(name: str) -> str:
    return name.lower().replace(" ", "-").replace(".", "")


def build(checkouts: str) -> str:
    pins = load_pins()
    missing = [identity for identity in pins if identity not in PACKAGES]
    if missing:
        raise SystemExit(
            "Package.resolved has packages this script does not know about: "
            + ", ".join(sorted(missing))
            + "\nAdd them to PACKAGES in scripts/generate_third_party_notices.py."
        )

    ordered = [i for i in PACKAGES if i in pins]
    sections: list[str] = []
    apache_users: list[str] = []

    toc = "\n".join(
        f"* [{PACKAGES[i][0]}](#{anchor(PACKAGES[i][0])})" for i in ordered
    ) + "\n* [cloudflared](#cloudflared)\n* [Appendix A: Apache License 2.0](#appendix-a-apache-license-20)"

    for identity in ordered:
        display, folder, purpose = PACKAGES[identity]
        pin = pins[identity]
        directory = os.path.join(checkouts, folder)

        lines = [f"## {display}", ""]
        lines.append(f"* Version: `{pin['version']}`")
        lines.append(f"* Upstream: {pin['url'].removesuffix('.git')}")
        lines.append(f"* Used for: {purpose}")
        lines.append("")

        if identity == "libdave-swift":
            lines.append(libdave_notice(directory, pin["revision"]))
            sections.append("\n".join(lines))
            continue

        license_file = read_first(directory, LICENSE_FILENAMES)
        if license_file is None and identity == "cbor":
            # This CLI-only checkout states its license in README.md.
            readme = read_first(directory, ("README.md",))
            if readme and "This project is licensed under the Apache License 2.0" in readme[1]:
                license_file = ("README.md", "Apache License 2.0")
        if license_file is None:
            raise SystemExit(f"No license file found for {display} in {directory}")
        filename, text = license_file

        if APACHE_MARKER in text.split("\n")[0] or text.lstrip().startswith(APACHE_MARKER):
            apache_users.append(display)
            lines.append(
                "Licensed under the Apache License, Version 2.0 — full text in "
                "[Appendix A](#appendix-a-apache-license-20)."
            )
            lines.append("")
        else:
            lines.append(f"License text (`{filename}`):")
            lines.append("")
            lines.append("```")
            lines.append(text)
            lines.append("```")
            lines.append("")

        notice_file = read_first(directory, NOTICE_FILENAMES)
        if notice_file is not None:
            notice_name, notice_text = notice_file
            lines.append(f"Notice (`{notice_name}`):")
            lines.append("")
            lines.append("```")
            lines.append(notice_text)
            lines.append("```")
            lines.append("")

        sections.append("\n".join(lines).rstrip() + "\n")

    apache_users.append("cloudflared")
    sections.append(
        "\n".join([
            "## cloudflared",
            "",
            f"* Version: `{cloudflared_version()}`",
            "* Upstream: https://github.com/cloudflare/cloudflared",
            "* Used for: Cloudflare Tunnel connector for the WebUI's public address. "
            "Bundled as Cloudflare's unmodified release binary.",
            "",
            "Copyright Cloudflare, Inc. Licensed under the Apache License, Version 2.0 — "
            "full text in [Appendix A](#appendix-a-apache-license-20).",
        ]) + "\n"
    )

    apache_source = None
    for identity in ordered:
        directory = os.path.join(checkouts, PACKAGES[identity][1])
        found = read_first(directory, LICENSE_FILENAMES)
        if found and (found[1].lstrip().startswith(APACHE_MARKER)):
            apache_source = found[1]
            break

    appendix = ["## Appendix A: Apache License 2.0", ""]
    if apache_users:
        appendix.append("Applies to: " + ", ".join(apache_users) + ".")
        appendix.append("")
    if apache_source:
        appendix.append("```")
        appendix.append(apache_source)
        appendix.append("```")
    sections.append("\n".join(appendix) + "\n")

    header = HEADER.format(generated=date.today().isoformat(), toc=toc)
    return header + "\n" + "\n---\n\n".join(sections)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkouts", default=None)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()

    checkouts = args.checkouts or default_checkouts()
    if not checkouts or not os.path.isdir(checkouts):
        print(
            "Could not find the SwiftPM checkouts directory. Open the project in Xcode "
            "(or run a build) so packages resolve, or pass --checkouts.",
            file=sys.stderr,
        )
        return 2

    generated = build(checkouts)

    if args.check:
        if not os.path.isfile(OUTPUT):
            print("THIRD-PARTY-NOTICES.md is missing.", file=sys.stderr)
            return 1
        with open(OUTPUT, encoding="utf-8") as handle:
            current = handle.read()
        # The generated-on date changes every day; compare everything else.
        if strip_date(current) != strip_date(generated):
            print("THIRD-PARTY-NOTICES.md is out of date — re-run this script.", file=sys.stderr)
            return 1
        return 0

    with open(OUTPUT, "w", encoding="utf-8") as handle:
        handle.write(generated)
    print(f"Wrote {os.path.relpath(OUTPUT, REPO_ROOT)}")
    return 0


def strip_date(text: str) -> str:
    return "\n".join(line for line in text.split("\n") if "as of " not in line)


if __name__ == "__main__":
    sys.exit(main())
