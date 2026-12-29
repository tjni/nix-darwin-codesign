# nix-darwin-codesign

A Nix overlay that ships Developer ID-signed variants of nixpkgs Darwin
applications, spliced hermetically into the Nix build. No keys in the
sandbox, no network access, no per-host signing dance — signatures are
produced once by an out-of-band ceremony, committed to this repo, and
applied deterministically when the package is built.

## What this buys you

For apps that need macOS runtime capabilities gated on Developer ID
signing — Touch ID Quick Unlock, TCC grants that survive rebuilds,
Keychain access groups, Gatekeeper-quiet launches — this overlay
closes the gap between "built from source via nixpkgs" and "runs like
a notarized release."

For apps that don't need those capabilities, this overlay is
unnecessary; the nixpkgs stock build is fine.

## Packages

| Attribute | Status |
|---|---|
| `keepassxc` | ✓ |

Contributions for other Darwin-signed apps are welcome. See
[`docs/proposal.md`](docs/proposal.md) for the design and the
per-package recipe.

## Caveats on re-use

The committed signatures and embedded provisioning profiles in this
repo are **this signer's** (Theodore Ni, team `5KA3K776LM`). If you
want the same apps signed for your own distribution, you'll need to
fork and run the ceremony against your own Apple Developer team. See
[`docs/proposal.md`](docs/proposal.md) §5 for the identity story and
what it means for forks.

Reasons you might use this overlay **without forking**:
- You specifically trust this signer's provenance of rebuilt Darwin
  binaries from nixpkgs.
- You're experimenting with the architecture and want a working
  reference.
- You're a developer on this overlay.

Reasons you probably want to fork:
- You have your own Apple Developer account and want signatures from
  your own team.
- Your threat model doesn't accept a third party re-signing binaries
  on your behalf.

## Installation

### Nix flakes

```nix
{
  inputs.nix-darwin-codesign.url = "github:tjni/nix-darwin-codesign";

  outputs = { nix-darwin-codesign, ... }: {
    # In an aarch64-darwin module, keep the signed package on its own lock.
    darwinModules.keepassxc = {
      environment.systemPackages = [
        nix-darwin-codesign.packages.aarch64-darwin.keepassxc
      ];
    };
  };
}
```

The signatures match one specific unsigned Nix store path. Use the
package above to keep that path stable across updates to your main
nixpkgs input. The overlay requires the same unsigned build as the
one recorded in `signatures/keepassxc/manifest.json`.

### Classic Nix overlay

Put this in your `configuration.nix` / home-manager config / any
module that sets `nixpkgs.overlays`:

```nix
{
  nixpkgs.overlays = [
    (import (builtins.fetchTarball
      "https://github.com/tjni/nix-darwin-codesign/archive/main.tar.gz") { }).overlays.default
  ];
}
```

Or pull a specific package through the classic entrypoint:

```nix
let
  nix-darwin-codesign = import (builtins.fetchTarball
    "https://github.com/tjni/nix-darwin-codesign/archive/main.tar.gz") { };
in
  nix-darwin-codesign.packages.keepassxc
```

The overlay replaces `pkgs.keepassxc` on Apple Silicon and leaves
the stock Linux package unchanged. The classic entrypoint requires
a nixpkgs revision that produces the same unsigned store path.

## Running a signing ceremony (per-package)

Each package has a `sign.sh` script that:
1. Builds the unsigned derivation
2. Decrypts the signer's p12 from sops-nix-deployed secrets
3. Creates a temporary keychain + imports the cert
4. Signs the app and its helpers, preserving the Qt plugins' ad hoc signatures
5. Extracts signatures via `codesign-splice`
6. Writes them under `signatures/<name>/`

To refresh KeePassXC after a nixpkgs bump, run these commands from
the repository root.

```sh
nix flake update nixpkgs
nix develop -c bash pkgs/keepassxc/sign.sh
out=$(nix build --no-link --print-out-paths .#keepassxc)
codesign --verify --deep --strict "$out/Applications/KeePassXC.app"
```

Before publishing, test Quick Unlock on a Touch ID Mac with an empty
database. Use a separate configuration and avoid opening a personal vault.

```sh
testdir=$(mktemp -d)
printf '[General]\nSingleInstance=false\n' > "$testdir/test.ini"
"$out/bin/keepassxc-cli" db-create -p "$testdir/Touch ID Test.kdbx"
TMPDIR="$testdir/" "$out/Applications/KeePassXC.app/Contents/MacOS/KeePassXC" \
  --config "$testdir/test.ini" --localconfig "$testdir/local.ini" \
  "$testdir/Touch ID Test.kdbx"
```

Enter the disposable password in the app once. Lock the database, click
**Unlock Database** and use Touch ID. Verify that the empty database
reopens and repeat the lock and unlock cycle. KeePassXC 2.8.0 can crash
as the window regains focus after authentication. Keep
`quick-unlock-activation.patch` until this test passes without it.

Commit the lock file and generated signatures together. The script
uses the existing Developer ID Application certificate. Apple issues
replacement certificates through the developer account.

To re-sign under a different Apple Developer team:
- Edit [`signer.json`](signer.json) at the repo root (`teamId`,
  signer name).
- Edit `pkgs/<name>/app.json` (the app's bundle identifier).
- Edit `signatures/<name>/entitlements.json` — profile-gated values
  (`com.apple.application-identifier`,
  `keychain-access-groups`) embed the App ID literally, so they
  need to match the teamId + bundleIdentifier above.
- Drop a new `developer-id.provisionprofile` into
  `signatures/<name>/` (obtainable from developer.apple.com under
  Certificates, Identifiers & Profiles).
- Run `pkgs/<name>/sign.sh`.

## Architecture

See [`docs/proposal.md`](docs/proposal.md) for:
- Security posture and trust model
- Threat model
- Why the wrapper / qt.conf swap is needed on Darwin
- Per-signer App ID namespace requirements
- Nixpkgs upstreamability path

## License

MIT (code). Signatures under `signatures/<name>/` include a signing
timestamp. The upstream authors retain copyright on their source.
