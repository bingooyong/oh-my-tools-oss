#!/usr/bin/env python3
"""Package a prebuilt universal DevPilot App without launching it or reading user state."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile


APP_ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = APP_ROOT.parents[1]
EXECUTABLES = ("Contents/MacOS/MacDevPilot", "Contents/Helpers/DevPilotRunner")
SIGNING_PROFILES = ("adhoc", "self-signed", "developer-id")
DEVELOPER_ID_AUTHORITY = "Developer ID Application:"
# The label of the default profile stays "ad-hoc" for existing provenance readers.
SIGNING_LABELS = {
    "adhoc": "ad-hoc",
    "self-signed": "self-signed",
    "developer-id": "Developer ID",
}
DOCUMENTS = (
    APP_ROOT / "docs/INSTALL.md",
    APP_ROOT / "docs/SERVICE-CATALOG.md",
    APP_ROOT / "docs/SMART-BREAK.md",
    REPOSITORY / "docs/mac-devpilot/MacDevPilot-Service-Configuration-AI-Prompt.md",
    REPOSITORY / "docs/mac-devpilot/devpilot.example.yaml",
)


def run(arguments, **kwargs):
    return subprocess.run(arguments, check=True, **kwargs)


def output(arguments, **kwargs):
    return subprocess.check_output(arguments, text=True, **kwargs).strip()


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def manifest(directory):
    """Record file bytes and internal symlinks without following links out of the App."""
    result = {}
    for path in sorted(directory.rglob("*")):
        relative = str(path.relative_to(directory))
        if path.is_symlink():
            target = os.readlink(path)
            if Path(target).is_absolute() or directory not in path.resolve().parents:
                raise ValueError("App contains a symlink outside its bundle")
            result[relative] = {"symlink": target}
        elif path.is_file():
            result[relative] = {"sha256": sha256(path)}
        elif not path.is_dir():
            raise ValueError("App contains a non-regular file")
    return result


def signature_fields(display):
    """Map each ``key=value`` line of ``codesign --display`` text to its trimmed values."""
    fields = {}
    for line in display.splitlines():
        key, separator, value = line.partition("=")
        if separator:
            fields.setdefault(key, []).append(value.strip())
    return fields


def team_identifier_problems(values, profile):
    """List why trimmed ``TeamIdentifier`` values fail ``profile``.

    codesign writes ``TeamIdentifier=not set`` for signatures without a team, and a
    blank value is always malformed. Only developer-id requires a real team; a
    self-signed certificate legitimately reports ``not set``.
    """
    if not values:
        return ["TeamIdentifier line is absent"]
    if not any(values):
        return ["TeamIdentifier is blank"]
    if profile == "developer-id" and any(
        value.casefold() == "not set" for value in values
    ):
        return ["TeamIdentifier is not set"]
    return []


def signature_problems(display, profile):
    """List why ``codesign --display --verbose=4`` text fails a signing profile.

    This only classifies text: it never runs codesign and never evaluates certificate
    trust, so an empty result is not proof of a trusted signature. Certificate names are
    never copied into the result.
    """
    if profile not in SIGNING_PROFILES:
        raise ValueError(f"Unknown signing profile: {profile!r}")
    fields = signature_fields(display)
    authorities = fields.get("Authority", [])
    team_identifiers = fields.get("TeamIdentifier", [])
    adhoc = "adhoc" in fields.get("Signature", [])
    developer_id = any(
        authority.startswith(DEVELOPER_ID_AUTHORITY) for authority in authorities
    )
    if profile == "adhoc":
        return [] if adhoc else ["Signature=adhoc line is absent"]
    problems = ["Signature=adhoc line is present"] if adhoc else []
    if profile == "developer-id":
        if not developer_id:
            problems.append(f"Authority={DEVELOPER_ID_AUTHORITY} line is absent")
        problems.extend(team_identifier_problems(team_identifiers, profile))
    else:
        # self-signed: certificate-signed, and not a Developer ID Application certificate.
        if not any(authorities):
            problems.append("Authority line is absent")
        problems.extend(team_identifier_problems(team_identifiers, profile))
        if developer_id:
            problems.append(
                f"Authority names {DEVELOPER_ID_AUTHORITY}; use the developer-id profile"
            )
    return problems


def signature_record(profile):
    """Provenance fields naming a verified signing profile."""
    return {"signing": SIGNING_LABELS[profile], "signingProfile": profile}


def verify_bundle(app, profile):
    run(["codesign", "--verify", "--deep", "--strict", str(app)])
    executables = {}
    for relative in EXECUTABLES:
        file = app / relative
        run(["codesign", "--verify", "--strict", str(file)])
        signature = subprocess.run(
            ["codesign", "--display", "--verbose=4", str(file)],
            check=True,
            capture_output=True,
            text=True,
        )
        problems = signature_problems(signature.stderr, profile)
        if problems:
            raise ValueError(
                f"{relative} does not match the {profile} signing profile: "
                + "; ".join(problems)
            )
        architectures = sorted(output(["lipo", "-archs", str(file)]).split())
        if architectures != ["arm64", "x86_64"]:
            raise ValueError("App and Runner must each contain arm64 and x86_64")
        executables[relative] = {"architectures": architectures, "sha256": sha256(file)}
    return executables


def verify_image(dmg, payload, mount, profile):
    expected = {path.name for path in payload.iterdir()}
    app_manifest = manifest(payload / "MacDevPilot.app")
    run(["hdiutil", "verify", str(dmg)])
    try:
        attachment = subprocess.check_output(
            [
                "hdiutil",
                "attach",
                "-readonly",
                "-nobrowse",
                "-noautoopen",
                "-mountpoint",
                str(mount),
                "-plist",
                str(dmg),
            ]
        )
        entities = plistlib.loads(attachment)["system-entities"]
        if not any(entity.get("mount-point") == str(mount) for entity in entities):
            raise ValueError("DMG was not mounted at the owned mount point")
        actual = {path.name for path in mount.iterdir()}
        if actual - {".fseventsd", ".Trashes", ".DS_Store"} != expected:
            raise ValueError("DMG payload differs from the explicit release allowlist")
        applications = mount / "Applications"
        if (
            not applications.is_symlink()
            or os.readlink(applications) != "/Applications"
        ):
            raise ValueError("Applications shortcut is missing or incorrect")
        if manifest(mount / "MacDevPilot.app") != app_manifest:
            raise ValueError("Mounted App does not match the staged App")
        verify_bundle(mount / "MacDevPilot.app", profile)
        for name in expected - {"MacDevPilot.app", "Applications"}:
            if sha256(mount / name) != sha256(payload / name):
                raise ValueError("Mounted document differs from its staged source")
    finally:
        if os.path.ismount(mount):
            # Never force-detach or remove files through a still-mounted volume.
            run(["hdiutil", "detach", str(mount)])


def build_parser():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=APP_ROOT / "build/MacDevPilot.app")
    parser.add_argument("--output-dir", type=Path, default=APP_ROOT / "build/release")
    parser.add_argument(
        "--tag", help="Expected release tag: mac-devpilot-v<bundle version>"
    )
    parser.add_argument(
        "--signing-profile",
        choices=SIGNING_PROFILES,
        default="adhoc",
        help=(
            "Signature required of App and Runner: "
            "adhoc (default), self-signed or developer-id"
        ),
    )
    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    app = args.app.resolve(strict=True)
    destination = args.output_dir.absolute()
    if destination.is_symlink():
        parser.error("Output directory must not be a symlink")
    if destination.exists() and (
        not destination.is_dir() or any(destination.iterdir())
    ):
        parser.error(
            "Output directory must be absent or empty; existing artifacts are preserved"
        )
    source_info = plistlib.loads(
        (APP_ROOT / "Apps/MacDevPilot/Info.plist").read_bytes()
    )
    bundle_info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    version = bundle_info["CFBundleShortVersionString"]
    if not isinstance(version, str) or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        parser.error("Expected a numeric major.minor.patch App version")
    if version != source_info["CFBundleShortVersionString"]:
        parser.error("Built App version does not match the checked-out source")
    if bundle_info["CFBundleVersion"] != source_info["CFBundleVersion"]:
        parser.error("Built App build number does not match the checked-out source")
    if bundle_info.get("CFBundleIdentifier") != "com.bingooyong.mac-devpilot":
        parser.error("Unexpected App bundle identifier")
    tag = "mac-devpilot-v" + version
    if args.tag is not None and args.tag != tag:
        parser.error("Release tag does not match the App version")
    commit = output(["git", "rev-parse", "HEAD"], cwd=REPOSITORY)
    dirty = bool(output(["git", "status", "--porcelain"], cwd=REPOSITORY))
    if args.tag is not None:
        tag_commit = output(
            ["git", "rev-parse", "refs/tags/" + tag + "^{commit}"], cwd=REPOSITORY
        )
        if tag_commit != commit or dirty:
            parser.error(
                "Tagged releases require a clean checkout at the exact tag commit"
            )
    executables = verify_bundle(app, args.signing_profile)
    run([
        sys.executable,
        str(APP_ROOT / "scripts/verify-tooldock-assets.py"),
        str(app / "Contents/Resources/ToolDock"),
    ])
    run([sys.executable, str(APP_ROOT / "scripts/smoke.py"), "--bundle-only", str(app)])
    destination.parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix="devpilot-release-", dir=destination.parent))
    mount = stage / "mount"
    try:
        payload = stage / "payload"
        assets = stage / "assets"
        payload.mkdir()
        assets.mkdir()
        mount.mkdir()
        staged_app = payload / "MacDevPilot.app"
        run(["ditto", str(app), str(staged_app)])
        if manifest(staged_app) != manifest(app):
            raise ValueError("Staged App differs from the input bundle")
        for source in DOCUMENTS:
            text = source.read_text().replace("../../../docs/mac-devpilot/", "")
            (payload / source.name).write_text(text)
            (assets / source.name).write_text(text)
        (payload / "Applications").symlink_to("/Applications", target_is_directory=True)
        dmg = assets / f"MacDevPilot-{version}-macos-universal.dmg"
        run(
            [
                "hdiutil",
                "create",
                "-volname",
                "DevPilot",
                "-srcfolder",
                str(payload),
                "-format",
                "UDZO",
                "-fs",
                "HFS+",
                str(dmg),
            ]
        )
        verify_image(dmg, payload, mount, args.signing_profile)
        provenance = {
            "schemaVersion": 1,
            "product": "Mac DevPilot",
            "version": version,
            "buildNumber": bundle_info["CFBundleVersion"],
            "tag": args.tag,
            "sourceCommit": commit,
            "sourceDirty": dirty,
            "createdAtUTC": datetime.now(timezone.utc).isoformat(),
            "minimumMacOS": bundle_info["LSMinimumSystemVersion"],
            **signature_record(args.signing_profile),
            "notarized": False,
            "executables": executables,
            "payload": sorted(path.name for path in payload.iterdir()),
            "dmg": {"file": dmg.name, "sha256": sha256(dmg)},
            "verification": {
                "signature": True,
                "universalArchitectures": True,
                "bundledToolDockResources": True,
                "helperRefusesUnsupportedRequests": True,
                "dmgReadOnlyMount": True,
                "mountedPayloadMatchesSource": True,
                "appLaunched": False,
            },
        }
        (assets / "release-provenance.json").write_text(
            json.dumps(provenance, indent=2) + "\n"
        )
        checksums = "".join(
            sha256(path) + "  " + path.name + "\n" for path in sorted(assets.iterdir())
        )
        (assets / "SHA256SUMS.txt").write_text(checksums)
        # Publish only verified assets, into an empty destination, without overwriting.
        destination.mkdir(exist_ok=True)
        for path in sorted(assets.iterdir()):
            with (
                path.open("rb") as source,
                (destination / path.name).open("xb") as target,
            ):
                shutil.copyfileobj(source, target)
        print(
            json.dumps(
                {"result": "PASS", "outputDirectory": str(destination), **provenance},
                indent=2,
            )
        )
    finally:
        if os.path.ismount(mount):
            print(f"Retained mounted staging directory: {stage}", file=sys.stderr)
        else:
            shutil.rmtree(stage)


if __name__ == "__main__":
    main()
