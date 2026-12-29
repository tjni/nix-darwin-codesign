# SPDX-FileCopyrightText: 2026 Theodore Ni <dev@ted.bio>
# SPDX-License-Identifier: MIT
#
# Two non-obvious overrides on top of nixpkgs' stock keepassxc:
#
# 1. CFBundleIdentifier is rewritten to the signer's App ID. Apple
#    reserves `org.keepassxc.keepassxc` to upstream's team, so any
#    re-signer needs their own reverse-DNS namespace.
#
# 2. qt.conf replaces makeBinaryWrapper. Only CFBundleExecutable
#    can claim profile-gated entitlements (Keychain access groups,
#    Touch ID Quick Unlock); the wrapper pattern puts the real Qt
#    binary at `.KeePassXC-wrapped`, which AMFI rejects for those
#    entitlements. Same pattern qgis uses.
{
  lib,
  keepassxc,
  qt6,
  lndir,
  bundleIdentifier ? null,
}:

let
  inherit (qt6) qtbase qtsvg qtdeclarative qttools;

  overrides = old: {
    # KeePassXC 2.8.0 can crash when Touch ID returns focus during unlock.
    # https://github.com/keepassxreboot/keepassxc/issues/14174
    patches = (old.patches or [ ]) ++ [ ./quick-unlock-activation.patch ];

    # `preFixup = ""` suppresses upstream's explicit wrapQtApp call
    # that runs even when `dontWrapQtApps = true`.
    dontWrapQtApps = true;
    preFixup = "";

    nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ lndir ];

    postInstall = (old.postInstall or "") + ''
      bundle=$out/Applications/KeePassXC.app
      mkdir -p "$bundle/Contents/PlugIns"
      lndir -silent ${qtbase}/${qtbase.qtPluginPrefix} "$bundle/Contents/PlugIns"
      lndir -silent ${qtsvg}/${qtbase.qtPluginPrefix} "$bundle/Contents/PlugIns"
      lndir -silent ${qtdeclarative}/${qtbase.qtPluginPrefix} "$bundle/Contents/PlugIns"
      lndir -silent ${qttools}/${qtbase.qtPluginPrefix} "$bundle/Contents/PlugIns"

      # Qt 6 also ships static archives, object files and qmake metadata
      # in PlugIns. macOS expects only loadable code in this directory.
      find "$bundle/Contents/PlugIns" -type l ! -name '*.dylib' -delete

      cat > "$bundle/Contents/Resources/qt.conf" <<'EOF'
      [Paths]
      Plugins = PlugIns
      EOF
    '';
  }
  // lib.optionalAttrs (bundleIdentifier != null) {
    postFixup = (old.postFixup or "") + ''
      # Info.plist's only occurrence of the upstream identifier is the
      # CFBundleIdentifier value itself, so a global substituteInPlace
      # is safe.
      plist="$out/Applications/KeePassXC.app/Contents/Info.plist"
      substituteInPlace "$plist" \
        --replace-fail "org.keepassxc.keepassxc" ${lib.escapeShellArg bundleIdentifier}
    '';
  };
in
keepassxc.overrideAttrs overrides
