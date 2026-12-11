#!/usr/bin/env python3
"""Signing-profile tests for package-release.py and the build-app.sh argument checks.

Every ``codesign --display`` sample is synthetic and uses obviously fake names. These
tests never call codesign, hdiutil, ditto or git, never use the network, never read a
keychain and never start a build. Run from the repository root:

    python3 -m unittest apps/mac-devpilot/scripts/test_package_release_signing.py -v
"""

import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SCRIPTS = Path(__file__).resolve().parent
BUILD_APP = SCRIPTS / "build-app.sh"
# The hyphenated script name cannot be imported, so load it by path. Importing only
# defines functions; packaging runs under the __main__ guard.
SPEC = importlib.util.spec_from_file_location(
    "package_release", SCRIPTS / "package-release.py"
)
package_release = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = package_release
SPEC.loader.exec_module(package_release)

signature_problems = package_release.signature_problems
PROFILES = package_release.SIGNING_PROFILES


def display(*lines):
    """Build synthetic ``codesign --display --verbose=4`` stderr text."""
    return "\n".join(lines) + "\n"


def without(text, *keys):
    """Drop every line whose key (the text before its first ``=``) is in ``keys``."""
    kept = [line for line in text.splitlines() if line.partition("=")[0] not in keys]
    return display(*kept)


def replacing(text, key, value):
    """Return ``text`` with every ``key=`` line replaced by one ``key=value`` line."""
    kept = [line for line in text.splitlines() if line.partition("=")[0] != key]
    return display(*(kept + [f"{key}={value}"]))


ADHOC = display(
    "Executable=/synthetic/MacDevPilot.app/Contents/Helpers/DevPilotRunner",
    "Identifier=example.devpilotrunner-SYNTHETIC",
    "Format=Mach-O universal (x86_64 arm64)",
    "CodeDirectory v=20400 size=10224 flags=0x2(adhoc) hashes=313+2 location=embedded",
    "Hash choices=sha256",
    "CDHash=0000000000000000000000000000000000000000",
    "Signature=adhoc",
    "Info.plist=not bound",
    "TeamIdentifier=not set",
    "Sealed Resources=none",
    "Internal requirements count=0 size=12",
    "Total signatures=1",
    "Chosen signature=1",
)

# A self-created code-signing certificate has no organizational unit, so codesign
# reports no team identifier for it.
SELF_SIGNED = display(
    "Executable=/synthetic/MacDevPilot.app/Contents/Helpers/DevPilotRunner",
    "Identifier=example.devpilotrunner-SYNTHETIC",
    "Format=Mach-O universal (x86_64 arm64)",
    "CodeDirectory v=20400 size=10752 flags=0x10000(runtime) hashes=313+2 location=embedded",
    "Hash choices=sha256",
    "CDHash=1111111111111111111111111111111111111111",
    "Signature size=3520",
    "Authority=DevPilot Dev Test SYNTHETIC",
    "Signed Time=Dec 10, 2026 at 9:00:00 AM",
    "Info.plist=not bound",
    "TeamIdentifier=not set",
    "Sealed Resources=none",
    "Internal requirements count=1 size=180",
    "Total signatures=1",
    "Chosen signature=1",
)

DEVELOPER_ID = display(
    "Executable=/synthetic/MacDevPilot.app",
    "Identifier=example.mac-devpilot",
    "Format=app bundle with Mach-O universal (x86_64 arm64)",
    "CodeDirectory v=20500 size=21684 flags=0x10000(runtime) hashes=671+3 location=embedded",
    "Hash choices=sha256",
    "CDHash=2222222222222222222222222222222222222222",
    "Signature size=8983",
    "Authority=Developer ID Application: Example Synthetic Developer (SYNTHETIC01)",
    "Authority=Developer ID Certification Authority",
    "Authority=Apple Root CA",
    "Timestamp=Dec 10, 2026 at 9:00:00 AM",
    "Info.plist entries=23",
    "TeamIdentifier=SYNTHETIC01",
    "Sealed Resources version=2 rules=13 files=5",
    "Internal requirements count=1 size=180",
    "Total signatures=1",
    "Chosen signature=1",
)

# An Apple platform binary has an authority chain but no team identifier.
APPLE_PLATFORM = display(
    "Executable=/synthetic/ls",
    "Identifier=example.ls",
    "Format=Mach-O universal (x86_64 arm64)",
    "CodeDirectory v=20400 size=425 flags=0x0(none) hashes=5+2 location=embedded",
    "Hash choices=sha256",
    "Signature size=4202",
    "Authority=macOS Software Signing",
    "Authority=Apple Code Signing Certification Authority",
    "Authority=Apple Root CA",
    "Info.plist=not bound",
    "TeamIdentifier=not set",
    "Sealed Resources=none",
)

SAMPLES = {"adhoc": ADHOC, "self-signed": SELF_SIGNED, "developer-id": DEVELOPER_ID}


@contextlib.contextmanager
def faked_commands(text, handle=lambda arguments: None, mounted=None):
    """Replace every external command package-release.py runs with a fake.

    ``codesign --display`` answers with ``text``. ``handle(arguments)`` lets a test
    imitate commands that must leave a file behind. ``hdiutil attach`` reports
    ``mounted`` as its mount point. Yields the paths whose signature was displayed.
    """
    displayed = []

    def run(arguments, **kwargs):
        handle(arguments)

    def show(arguments, **kwargs):
        displayed.append(arguments[-1])
        return mock.Mock(stderr=text)

    def attach(arguments, **kwargs):
        return plistlib.dumps({"system-entities": [{"mount-point": mounted}]})

    with (
        mock.patch.object(package_release, "run", side_effect=run),
        mock.patch.object(package_release, "output", return_value="x86_64 arm64"),
        mock.patch("subprocess.run", side_effect=show),
        mock.patch("subprocess.check_output", side_effect=attach),
    ):
        yield displayed


class SignatureProfileMatrixTests(unittest.TestCase):
    def test_each_profile_accepts_only_its_own_signature(self):
        for sample, text in SAMPLES.items():
            for profile in PROFILES:
                with self.subTest(sample=sample, profile=profile):
                    problems = signature_problems(text, profile)
                    if sample == profile:
                        self.assertEqual(problems, [])
                    else:
                        self.assertNotEqual(problems, [])

    def test_empty_text_fails_every_profile(self):
        for profile in PROFILES:
            for text in ("", "\n", "Executable=/synthetic/MacDevPilot.app\n"):
                with self.subTest(profile=profile, text=text):
                    self.assertNotEqual(signature_problems(text, profile), [])

    def test_unknown_profile_is_rejected(self):
        for profile in ("", "ad-hoc", "DeveloperID", None):
            with self.subTest(profile=profile), self.assertRaises(ValueError):
                signature_problems(ADHOC, profile)


class AdhocProfileTests(unittest.TestCase):
    def test_requires_the_signature_adhoc_line(self):
        absent = ["Signature=adhoc line is absent"]
        self.assertEqual(signature_problems(SELF_SIGNED, "adhoc"), absent)
        self.assertEqual(signature_problems(DEVELOPER_ID, "adhoc"), absent)

    def test_signature_size_is_not_a_signature_type(self):
        # Real display output has a "Signature size=" key; it must not read as ad-hoc.
        self.assertNotEqual(signature_problems(APPLE_PLATFORM, "adhoc"), [])

    def test_marker_inside_another_key_does_not_count(self):
        misleading = display("Identifier=Signature=adhoc", "TeamIdentifier=not set")
        self.assertEqual(
            signature_problems(misleading, "adhoc"),
            ["Signature=adhoc line is absent"],
        )


class SelfSignedProfileTests(unittest.TestCase):
    def test_accepts_a_team_identifier_or_not_set(self):
        for team in (
            "not set",
            "not set ",
            "  not set",
            "SYNTH00001",
            "  SYNTH00001  ",
        ):
            with self.subTest(team=team):
                text = replacing(SELF_SIGNED, "TeamIdentifier", team)
                self.assertEqual(signature_problems(text, "self-signed"), [])

    def test_rejects_a_blank_team_identifier(self):
        for team in ("", " ", "   ", "\t"):
            with self.subTest(team=team):
                text = replacing(SELF_SIGNED, "TeamIdentifier", team)
                self.assertEqual(
                    signature_problems(text, "self-signed"),
                    ["TeamIdentifier is blank"],
                )

    def test_requires_an_authority_line(self):
        # An ad-hoc signature also reports TeamIdentifier=not set.
        self.assertEqual(
            signature_problems(without(ADHOC, "Signature"), "self-signed"),
            ["Authority line is absent"],
        )
        self.assertEqual(
            signature_problems(display("Authority="), "self-signed"),
            ["Authority line is absent", "TeamIdentifier line is absent"],
        )

    def test_requires_a_team_identifier_line(self):
        self.assertEqual(
            signature_problems(without(SELF_SIGNED, "TeamIdentifier"), "self-signed"),
            ["TeamIdentifier line is absent"],
        )

    def test_rejects_an_adhoc_signature(self):
        self.assertEqual(
            signature_problems(ADHOC, "self-signed"),
            ["Signature=adhoc line is present", "Authority line is absent"],
        )

    def test_rejects_a_developer_id_signature(self):
        # Developer ID must be recorded as developer-id, never as self-signed.
        self.assertEqual(
            signature_problems(DEVELOPER_ID, "self-signed"),
            ["Authority names Developer ID Application:; use the developer-id profile"],
        )


class DeveloperIDProfileTests(unittest.TestCase):
    def test_requires_a_developer_id_application_authority(self):
        absent = ["Authority=Developer ID Application: line is absent"]
        unset = ["TeamIdentifier is not set"]
        self.assertEqual(
            signature_problems(SELF_SIGNED, "developer-id"), absent + unset
        )
        self.assertEqual(
            signature_problems(APPLE_PLATFORM, "developer-id"), absent + unset
        )
        intermediate = display(
            "Authority=Developer ID Certification Authority",
            "Authority=Apple Root CA",
            "TeamIdentifier=SYNTHETIC01",
        )
        self.assertEqual(signature_problems(intermediate, "developer-id"), absent)

    def test_requires_a_set_team_identifier(self):
        unset = ["TeamIdentifier is not set"]
        for team in ("not set", "not set ", "  not set", "NOT SET", "Not Set"):
            with self.subTest(team=team):
                text = replacing(DEVELOPER_ID, "TeamIdentifier", team)
                self.assertEqual(signature_problems(text, "developer-id"), unset)

    def test_rejects_a_blank_team_identifier(self):
        for team in ("", " ", "   ", "\t", " \t "):
            with self.subTest(team=team):
                text = replacing(DEVELOPER_ID, "TeamIdentifier", team)
                self.assertEqual(
                    signature_problems(text, "developer-id"),
                    ["TeamIdentifier is blank"],
                )

    def test_accepts_a_padded_real_team_identifier(self):
        text = replacing(DEVELOPER_ID, "TeamIdentifier", "  SYNTHETIC01  ")
        self.assertEqual(signature_problems(text, "developer-id"), [])

    def test_requires_a_team_identifier_line(self):
        self.assertEqual(
            signature_problems(without(DEVELOPER_ID, "TeamIdentifier"), "developer-id"),
            ["TeamIdentifier line is absent"],
        )

    def test_rejects_an_adhoc_signature(self):
        text = display(
            "Signature=adhoc",
            "Authority=Developer ID Application: Synthetic (SYNTHETIC01)",
            "TeamIdentifier=SYNTHETIC01",
        )
        self.assertEqual(
            signature_problems(text, "developer-id"),
            ["Signature=adhoc line is present"],
        )

    def test_reports_every_problem(self):
        text = display("Signature=adhoc", "Authority=DevPilot Dev Test SYNTHETIC")
        self.assertEqual(
            signature_problems(text, "developer-id"),
            [
                "Signature=adhoc line is present",
                "Authority=Developer ID Application: line is absent",
                "TeamIdentifier line is absent",
            ],
        )


class SignatureTextTests(unittest.TestCase):
    def test_tolerates_blank_lines_and_a_missing_final_newline(self):
        padded = "\n\n" + DEVELOPER_ID + "\n\n"
        self.assertEqual(signature_problems(padded, "developer-id"), [])
        self.assertEqual(signature_problems(ADHOC.rstrip("\n"), "adhoc"), [])

    def test_splits_on_the_first_equals_sign_only(self):
        fields = package_release.signature_fields(DEVELOPER_ID)
        self.assertEqual(
            fields["Authority"],
            [
                "Developer ID Application: Example Synthetic Developer (SYNTHETIC01)",
                "Developer ID Certification Authority",
                "Apple Root CA",
            ],
        )
        self.assertEqual(fields["TeamIdentifier"], ["SYNTHETIC01"])
        self.assertEqual(fields["Signature size"], ["8983"])
        self.assertNotIn("Signature", fields)
        self.assertEqual(
            package_release.signature_fields("Info.plist entries=23\n"),
            {"Info.plist entries": ["23"]},
        )

    def test_trims_field_values(self):
        fields = package_release.signature_fields(
            "TeamIdentifier=  SYNTHETIC01  \nAuthority=\tDevPilot Dev Test SYNTHETIC\t\n"
        )
        self.assertEqual(fields["TeamIdentifier"], ["SYNTHETIC01"])
        self.assertEqual(fields["Authority"], ["DevPilot Dev Test SYNTHETIC"])


class SignatureRecordTests(unittest.TestCase):
    def test_default_profile_keeps_the_published_label(self):
        self.assertEqual(
            package_release.signature_record("adhoc"),
            {"signing": "ad-hoc", "signingProfile": "adhoc"},
        )

    def test_every_profile_is_named(self):
        for profile in PROFILES:
            with self.subTest(profile=profile):
                record = package_release.signature_record(profile)
                self.assertEqual(record["signingProfile"], profile)
                self.assertTrue(record["signing"])

    def test_unknown_profile_cannot_be_recorded(self):
        with self.assertRaises(KeyError):
            package_release.signature_record("bogus")


class PackagingArgumentTests(unittest.TestCase):
    def test_default_profile_is_adhoc(self):
        arguments = package_release.build_parser().parse_args([])
        self.assertEqual(arguments.signing_profile, "adhoc")

    def test_every_profile_is_accepted(self):
        for profile in PROFILES:
            with self.subTest(profile=profile):
                arguments = package_release.build_parser().parse_args(
                    ["--signing-profile", profile]
                )
                self.assertEqual(arguments.signing_profile, profile)

    def test_unknown_profile_exits_before_any_bundle_is_read(self):
        stderr = io.StringIO()
        with (
            contextlib.redirect_stderr(stderr),
            self.assertRaises(SystemExit) as raised,
        ):
            package_release.build_parser().parse_args(["--signing-profile", "bogus"])
        self.assertEqual(raised.exception.code, 2)
        self.assertIn("invalid choice: 'bogus'", stderr.getvalue())


class SyntheticBundleTests(unittest.TestCase):
    """A throwaway bundle holding two placeholder files that are never executed."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="devpilot-signing-test-")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.app = self.root / "MacDevPilot.app"
        for relative in package_release.EXECUTABLES:
            target = self.app / relative
            target.parent.mkdir(parents=True)
            target.write_bytes(b"synthetic placeholder, never executed")


class VerifyBundleTests(SyntheticBundleTests):
    def executables(self, base):
        return [str(base / relative) for relative in package_release.EXECUTABLES]

    def test_strict_verification_precedes_the_profile_check(self):
        requested = []
        with faked_commands(DEVELOPER_ID, handle=requested.append):
            package_release.verify_bundle(self.app, "developer-id")
        self.assertEqual(
            requested,
            [
                ["codesign", "--verify", "--deep", "--strict", str(self.app)],
                *[
                    ["codesign", "--verify", "--strict", path]
                    for path in self.executables(self.app)
                ],
            ],
        )

    def test_profile_is_checked_against_app_and_runner(self):
        with faked_commands(DEVELOPER_ID) as displayed:
            result = package_release.verify_bundle(self.app, "developer-id")
        self.assertEqual(displayed, self.executables(self.app))
        self.assertEqual(sorted(result), sorted(package_release.EXECUTABLES))
        for entry in result.values():
            self.assertEqual(entry["architectures"], ["arm64", "x86_64"])

    def test_mismatched_profile_fails_closed(self):
        cases = (
            (ADHOC, "developer-id"),
            (DEVELOPER_ID, "adhoc"),
            (DEVELOPER_ID, "self-signed"),
            (SELF_SIGNED, "adhoc"),
        )
        for text, profile in cases:
            with self.subTest(profile=profile), faked_commands(text):
                with self.assertRaises(ValueError) as raised:
                    package_release.verify_bundle(self.app, profile)
                self.assertIn(
                    f"does not match the {profile} signing profile",
                    str(raised.exception),
                )


class VerifyImageTests(SyntheticBundleTests):
    def test_profile_is_checked_against_the_mounted_copy(self):
        payload, mount = self.root / "payload", self.root / "mount"
        for volume in (payload, mount):
            volume.mkdir()
            shutil.copytree(self.app, volume / "MacDevPilot.app")
            (volume / "INSTALL.md").write_text("synthetic install notes\n")
            (volume / "Applications").symlink_to("/Applications")
        image = self.root / "synthetic.dmg"
        image.write_bytes(b"synthetic disk image")
        mounted_app = mount / "MacDevPilot.app"
        with faked_commands(ADHOC, mounted=str(mount)) as displayed:
            package_release.verify_image(image, payload, mount, "adhoc")
            self.assertEqual(
                displayed,
                [
                    str(mounted_app / relative)
                    for relative in package_release.EXECUTABLES
                ],
            )
            with self.assertRaises(ValueError):
                package_release.verify_image(image, payload, mount, "developer-id")


class PackagingTests(SyntheticBundleTests):
    """Run main() end to end with every external command faked."""

    def setUp(self):
        super().setUp()
        source = package_release.APP_ROOT / "Apps/MacDevPilot/Info.plist"
        info = plistlib.loads(source.read_bytes())
        # The source file carries build variables; the built bundle carries the literal.
        info["CFBundleIdentifier"] = "com.bingooyong.mac-devpilot"
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))

    @staticmethod
    def fake_output(arguments, **kwargs):
        if arguments[0] == "lipo":
            return "x86_64 arm64"
        if arguments[0] == "git" and "rev-parse" in arguments:
            return "0" * 40
        return ""

    def package(self, profile, text, directory):
        output = directory / "release"

        def handle(arguments):
            if arguments[0] == "ditto":
                shutil.copytree(arguments[1], arguments[2])
            elif arguments[0] == "hdiutil" and "create" in arguments:
                Path(arguments[-1]).write_bytes(b"synthetic disk image")

        arguments = [
            "package-release.py",
            "--app",
            str(self.app),
            "--output-dir",
            str(output),
            "--signing-profile",
            profile,
        ]
        with (
            faked_commands(text, handle),
            mock.patch.object(package_release, "output", side_effect=self.fake_output),
            mock.patch.object(package_release, "verify_image") as verify_image,
            mock.patch.object(sys, "argv", arguments),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            package_release.main()
        provenance = json.loads((output / "release-provenance.json").read_text())
        return verify_image, provenance

    def test_profile_switch_is_validated_and_recorded(self):
        for profile in PROFILES:
            with self.subTest(profile=profile):
                directory = self.root / profile
                directory.mkdir()
                verify_image, record = self.package(
                    profile, SAMPLES[profile], directory
                )
                self.assertEqual(
                    verify_image.call_args.args,
                    (mock.ANY, mock.ANY, mock.ANY, profile),
                )
                self.assertEqual(record["signingProfile"], profile)
                self.assertEqual(
                    record["signing"], package_release.SIGNING_LABELS[profile]
                )
                self.assertIs(record["notarized"], False)

    def test_mismatched_profile_stops_before_staging(self):
        for text, profile in ((ADHOC, "developer-id"), (DEVELOPER_ID, "adhoc")):
            with self.subTest(profile=profile):
                directory = self.root / profile
                directory.mkdir()
                with self.assertRaises(ValueError):
                    self.package(profile, text, directory)
                self.assertEqual(list(directory.iterdir()), [])


@unittest.skipUnless(
    Path("/bin/bash").is_file() and BUILD_APP.is_file(),
    "requires build-app.sh and bash",
)
class BuildAppArgumentTests(unittest.TestCase):
    """Only argument validation runs; every case must exit before xcodebuild starts."""

    def build(self, *arguments, identity=None):
        environment = {
            key: value
            for key, value in os.environ.items()
            if key != "DEVPILOT_SIGN_IDENTITY"
        }
        if identity is not None:
            environment["DEVPILOT_SIGN_IDENTITY"] = identity
        process = subprocess.Popen(
            ["/bin/bash", str(BUILD_APP), *arguments],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=environment,
            start_new_session=True,
        )
        try:
            stdout, stderr = process.communicate(timeout=60)
        except subprocess.TimeoutExpired:
            # A regression that skips validation must not be allowed to keep building.
            os.killpg(process.pid, signal.SIGKILL)
            process.communicate()
            raise
        return subprocess.CompletedProcess(
            process.args, process.returncode, stdout, stderr
        )

    def test_help_documents_every_profile(self):
        result = self.build("--help")
        self.assertEqual(result.returncode, 0)
        self.assertIn("--signing-profile adhoc|self-signed|developer-id", result.stdout)
        self.assertIn("DEVPILOT_SIGN_IDENTITY", result.stdout)

    def test_unknown_profile_fails_fast(self):
        result = self.build("--signing-profile", "bogus")
        self.assertEqual(result.returncode, 64)
        self.assertIn("Expected adhoc, self-signed or developer-id", result.stderr)
        self.assertNotIn("xcodebuild", result.stdout)

    def test_missing_profile_value_fails_fast(self):
        result = self.build("--signing-profile")
        self.assertEqual(result.returncode, 64)
        self.assertIn("Missing signing profile", result.stderr)

    def test_certificate_profiles_require_an_identity(self):
        for profile in ("self-signed", "developer-id"):
            for identity in (None, "", " \t"):
                with self.subTest(profile=profile, identity=identity):
                    result = self.build("--signing-profile", profile, identity=identity)
                    self.assertEqual(result.returncode, 64)
                    self.assertIn(
                        f"Signing profile {profile} requires DEVPILOT_SIGN_IDENTITY",
                        result.stderr,
                    )
                    self.assertNotIn("xcodebuild", result.stdout)

    def test_validation_errors_do_not_print_the_identity(self):
        identity = "SYNTHETIC IDENTITY MUST NOT BE PRINTED"
        result = self.build("--signing-profile", "bogus", identity=identity)
        self.assertEqual(result.returncode, 64)
        self.assertNotIn(identity, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
