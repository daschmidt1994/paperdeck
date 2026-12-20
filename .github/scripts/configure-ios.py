"""Configure only the Runner Release target on an ephemeral macOS runner."""
import os
import plistlib
import re
import sys
from pathlib import Path

team = os.environ["IOS_TEAM_ID"]
profile = plistlib.loads(Path(sys.argv[1]).read_bytes())
uuid = profile["UUID"]
bundle = "at.daschmidt.paperdeck"
entitlements = profile["Entitlements"]
if not (
    re.fullmatch(r"[A-Z0-9]{10}", team)
    and re.fullmatch(r"[0-9a-fA-F-]{36}", uuid)
    and team in profile["TeamIdentifier"]
    and entitlements["application-identifier"].endswith("." + bundle)
    and entitlements.get("aps-environment") == "production"
    and not profile.get("ProvisionedDevices")
    and not profile.get("ProvisionsAllDevices")
):
    sys.exit("Expected an App Store profile for Runner with production push enabled")

# Preserve the OpenStep document and Flutter's project migration markers.
project = Path("ios/Runner.xcodeproj/project.pbxproj")
source = project.read_text()
blocks = re.findall(r"isa = XCBuildConfiguration;[^{}]*buildSettings = [{][^{}]*[}];\s*name = Release;", source)
runner, = (block for block in blocks if f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};" in block)
settings = f"""
                CODE_SIGN_STYLE = Manual;
                DEVELOPMENT_TEAM = {team};
                "CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "Apple Distribution";
                PROVISIONING_PROFILE_SPECIFIER = "{uuid}";
"""
project.write_text(source.replace(runner, runner.replace("buildSettings = {", "buildSettings = {" + settings)))

options = plistlib.loads(Path("ios/ExportOptions-AppStore.plist").read_bytes())
options["teamID"] = team
options["provisioningProfiles"][bundle] = uuid
Path(sys.argv[2]).write_bytes(plistlib.dumps(options))
print(uuid)
