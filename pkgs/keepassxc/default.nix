# SPDX-FileCopyrightText: 2026 Theodore Ni <dev@ted.bio>
# SPDX-License-Identifier: MIT
#
# Signed KeePassXC for Darwin. See ../../README.md for the
# per-signer onboarding flow.
{
  lib,
  stdenvNoCC,
  callPackage,
  codesign-splice,
  keepassxc,
  qt6,
  lndir,
}:

let
  signer = builtins.fromJSON (builtins.readFile ../../signer.json);
  app = builtins.fromJSON (builtins.readFile ./app.json);
  inherit (app) bundleIdentifier;

  # Derived so the display string can't drift from teamId / name.
  identity = "Developer ID Application: ${signer.name} (${signer.teamId})";

  signaturesDir = ../../signatures/keepassxc;
  manifest = builtins.fromJSON (builtins.readFile (signaturesDir + "/manifest.json"));
  provisioningProfile = signaturesDir + "/developer-id.provisionprofile";

  entitlements = callPackage ../../lib/entitlements.nix {
    spec = builtins.fromJSON (builtins.readFile (signaturesDir + "/entitlements.json"));
  };

  unsignedDrv = callPackage ./unsigned.nix {
    inherit keepassxc qt6 lndir bundleIdentifier;
  };

  codesign = import ../../lib/codesign.nix {
    inherit lib stdenvNoCC codesign-splice;
  };

  signedDrv = codesign
    {
      signatures = signaturesDir;
      inherit provisioningProfile;
      bundleRelPath = "Applications/KeePassXC.app";
      inherit identity;
    }
    unsignedDrv;
in
signedDrv.overrideAttrs (old: {
  # Keep the unsigned derivation available to sign.sh during upgrades.
  preInstall = lib.optionalString (manifest.unsigned_drv_output != unsignedDrv.outPath) ''
    echo "KeePassXC signatures do not match this build. Run pkgs/keepassxc/sign.sh to refresh them." >&2
    exit 1
  '';
  # The recursive copy dereferences bin/ too. Point the commands back
  # at the signed helpers instead of leaving unsigned copies on PATH.
  postInstall = ''
    for helper in keepassxc-cli keepassxc-proxy; do
      ln -sfn "../Applications/KeePassXC.app/Contents/MacOS/$helper" "$out/bin/$helper"
    done
  '';
  passthru = (old.passthru or { }) // { inherit entitlements; };
})
