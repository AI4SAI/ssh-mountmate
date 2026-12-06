# AI4SAI signed updates and local release custody

AI4SAI SSH MountMate starts its own version line at **v0.0.1**. Its update REST API,
release-page and Atom fallbacks, asset URL validation, and signing verifier all use
`AI4SAI/ssh-mountmate`. The upstream Stardust0831 version line and signing key are
not trusted by these builds. Existing upstream installations must install this
first AI4SAI release manually; version numbers from the two lines are not an upgrade
ordering. Application data locations remain compatible, so these are not isolated
side-by-side installations.

## Trust format

The client embeds only `distribution/update-public-keys.json`. Ed25519 signs the
exact bytes of `SSHMountMate-update-manifest-v1.json`; the detached 64-byte signature
is base64 in `SSHMountMate-update-manifest-v1.sig`. The manifest binds its key ID,
canonical SemVer, stable/prerelease channel, and all six canonical ZIP names, sizes
and SHA-256 hashes. Strict Ed25519 verification, URL restrictions, GitHub REST
digests and sizes, archive checks, and update rollback remain enabled.

The official AI4SAI trust root is:

- Key ID: `ed25519-b08e12aa2abcc82b`
- SHA-256 of the raw 32-byte public key:
  `b08e12aa2abcc82b8c1668e7f1ce9c0752e515c8bd14626f29d87b6a50318e1f`

The key ID is `ed25519-` plus the first 16 lowercase hex digits of that SHA-256.
The full fingerprint should be checked through an independent owner-controlled
channel before the first installation. A public key downloaded beside a package
is not, by itself, an independent trust anchor.

## Owner-only private storage

The release private key is **only on the owner's local machine**:

`/home/stardust/.local/share/orca-native/bots/20/ssh-mountmate-signing/update-ed25519.pkcs8.b64`

The containing directory is outside every Git repository, mode `0700`; the private
file is mode `0600`, owned by the local user. Its format is standard base64 of an
Ed25519 PKCS#8 DER private key. The adjacent `update-public-keys.json` contains only
public information. Never display the private file, pass its contents as an argument
or environment variable, or copy it into a checkout, build directory, `/tmp`, GitHub
Secrets, runners, logs, chats, release assets or CI artifacts.

No CI environment or repository secret holds this identity. The release workflow
has no production signing or publication job. Its ephemeral test key only exercises
the signing code in memory and is never embedded as the official trust root.

The owner should arrange an encrypted offline backup under their own custody and
test recovery locally; this release procedure does not create or upload a backup.
Losing the key without a bridge release can strand installed clients. Access to the
local machine and private file still permits signing; this is a custody policy, not
a separate hardware or passphrase approval mechanism.

To create a future dedicated identity on a controlled machine, use a new private
directory outside Git and never overwrite the current key:

```bash
mkdir -m 700 /absolute/private/directory
git -C /absolute/private/directory rev-parse --git-dir  # must fail: outside Git
cargo build --locked --release -p mountmate-core --bin update-signing
(umask 077; set -o noclobber
 target/release/update-signing generate /absolute/private/directory/update-public-keys.json \
   > /absolute/private/directory/update-ed25519.pkcs8.b64)
chmod 600 /absolute/private/directory/update-ed25519.pkcs8.b64
```

The `generate` command writes private material to stdout, so keep the redirection
and never pipe it into a logging command. To derive the full public fingerprint
without displaying private material:

```bash
openssl base64 -d -A < /absolute/private/directory/update-ed25519.pkcs8.b64 \
  | openssl pkey -inform DER -pubout -outform DER \
  | tail -c 32 | sha256sum
```

## Explicit local release procedure

Use Linux with Bash, Git, GitHub CLI, jq, curl, OpenSSL 3, unzip and GNU coreutils.
Review the exact source and workflow before building. The candidate workflow checks
out `github.sha`, runs quality checks and all six platform builds, then uploads the
unsigned `SSHMountMate-release-set` plus the public-only `SSHMountMate-release-verifier`.
Linux packages additionally pass the eight userspace/architecture runtime jobs in
[linux-compatibility.md](linux-compatibility.md) before release aggregation. The local
entry point requires these jobs as well as all six platform builds.
No release private key is involved. `candidate.json` records the repository, exact
source SHA, run ID, run attempt, version, key ID and public fingerprint.

Check out that exact source SHA. Obtain the specific successful **Release SSH
MountMate** run ID from its URL; do not select an arbitrary latest run. Each command
below requires an explicit tag, full SHA and run ID. Replace the example SHA/run and
choose a new staging directory outside the source checkout:

```bash
bash scripts/release-local.sh prepare v0.0.2 FULL_40_CHARACTER_SHA EXACT_RUN_ID /absolute/release-staging
bash scripts/release-local.sh sign v0.0.2 FULL_40_CHARACTER_SHA EXACT_RUN_ID /absolute/release-staging \
  /home/stardust/.local/share/orca-native/bots/20/ssh-mountmate-signing/update-ed25519.pkcs8.b64
bash scripts/release-local.sh publish v0.0.2 FULL_40_CHARACTER_SHA EXACT_RUN_ID /absolute/release-staging \
  release-notes/v0.0.2.md
```

`prepare` requires the successful run's exact source and workflow, six successful
platform jobs, matching provenance and public key, GitHub artifact archive digests,
the complete package checksums, intact ZIPs and direct Windows executables identical
to the ZIP contents. It downloads the verifier from the same checked run. This
verifier receives only public data; only the local OpenSSL process receives the
private key through an anonymous pipe. As with the packages, the verifier's origin
depends on the reviewed source and GitHub Actions; owners can additionally build
and inspect it locally before release.

`sign` checks the same evidence again, requires owner-only key permissions and a
non-Git permanent key location, checks the full derived public fingerprint, signs
the exact manifest bytes, and runs the existing Rust client verifier on all six
packages. There is no automatic signing of future runs. Every future release needs
a new explicit local signing action and separate owner authorization.

`publish` uses the already signed files. It refuses an existing release or a tag
pointing to different source, creates a draft, checks its real asset digests against
the signed manifest using the canonical future URLs, then publishes. It downloads
every asset anonymously, compares bytes, verifies signatures and checks the current
version through the real updater. Failed post-publication verification restores the
release to draft when GitHub is reachable. It never overwrites remote assets; inspect
a retained draft before any recovery. Keep the staging evidence until acceptance.

The **Verify published AI4SAI release** workflow follows publication with anonymous
downloads, client verification, manifest/package tamper rejection, and the existing
REST, stable-page and Atom fallback live tests. Before the very first publication,
candidate CI explicitly defers live tests because no AI4SAI release exists yet;
local publication and the post-publication workflow must complete those checks.

## Assets and remaining limits

The six canonical ZIPs are the signed update payloads: Linux, macOS and Windows,
each for x64 and ARM64. Linux and Windows are onefile packages; macOS is an `.app`.
The two convenience Windows `.exe` downloads are checked to be identical to their
signed ZIP contents. `SHA256SUMS.txt` covers the packages and auxiliary files;
`BUILD-PROVENANCE.json` records the checked build source. Neither auxiliary file
replaces the signed manifest or independently authenticates source provenance.

Signing controls what installed clients accept as an automatic update. Someone
with repository release permissions can still create a release page or upload
invalid files; clients reject files without a valid signature and matching hashes.
The packages are not Windows Authenticode signed or Apple Developer ID notarized.
Manual browser installations require independent first-trust checks. Legacy
Windows/Linux onedir layouts remain manual-update only.

## Rotation

Add a new public key beside the old key and publish a bridge release signed by the
old key. After an adoption period, explicitly sign later releases with the new key.
Keep the old public record while supported clients and rollback paths need it.
Never silently replace a key ID or remove the only key older installed clients trust.
