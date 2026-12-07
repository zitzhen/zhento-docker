# zhento-docker
zhentoOS's Docker image

## Layout

- `install-app/` — runner (`run.sh`) plus one `*.sh` per preinstalled application;
  every script in the directory is executed during the build.
- `add-zgs-source/` — registers [ZGS](https://apt.zitzhen.cn), the ZIT General
  Software Source, as a default apt source.
- `edit-os-release/`, `edit-etc-issue/` — replace the OS branding files.
- `scripts/` — the release tooling: the repository gate, version resolution,
  the image smoke test, the release manifest writer and the Docker Hub
  destination (`docker-hub.sh`).
- `tests/` — unit tests for those scripts (`sh tests/run.sh`).
- `.github/workflows/` — CI, CIBuild and the release mirror.

## Versioning

`VERSION_ID` in [`edit-os-release/os-release`](edit-os-release/os-release) is the
single source of truth: it is the version the image reports as `/etc/os-release`,
and `scripts/version.sh` derives the release tag (`vX.Y.Z`) and every asset name
from it. `PRETTY_NAME` must be `zhenTo <VERSION_ID>(docker)`.

To release a new version, bump both lines and tag the commit:

```bash
# edit VERSION_ID="0.2.0" and PRETTY_NAME="zhenTo 0.2.0(docker)"
git commit -am "chore: bump version to 0.2.0"
git tag v0.2.0
git push origin main --tags
```

A tag that disagrees with `VERSION_ID` fails the build, and CIBuild refuses to
touch a release for a version that is already published — bump the version
instead of re-releasing one.

Merging does not publish. A push to `main` only verifies that the tree still
builds; CIBuild runs on a `v*` tag or by hand, so `:<VERSION_ID>` enters the
registry once, at the moment it is released, and keeps identifying the same
bytes afterwards. Earlier versions of this pipeline rebuilt and re-pushed the
version tag on every merge, which left `:0.1.0` pointing at nine different
images; that is what the split is there to prevent.

### Identity fields

`os-release` is copied over the base image's file verbatim, so every field it
does not list disappears. Only `NAME` and `PRETTY_NAME` carry the branding; the
identity fields must keep saying Ubuntu:

| Field | Value | Why it must not be branded |
|---|---|---|
| `ID` | `ubuntu` | Installer scripts (`get.docker.com`, NodeSource, ...) dispatch on `ID` alone and never consult `ID_LIKE`. Any other value makes them report "unsupported distribution" and abort. |
| `VERSION` | `<VERSION_ID> (docker)` | Shown by tooling that prefers `VERSION` over `VERSION_ID`; it must follow `VERSION_ID`. |
| `VERSION_CODENAME`, `UBUNTU_CODENAME` | base image codename (`resolute` for `ubuntu:26.04`) | Used to build repository URLs. A renamed codename produces a URL that does not exist, which is worse than no codename. It must therefore be updated with the `FROM` tag. |

`scripts/check-branding.sh` enforces all of this, and
`scripts/image-smoke-test.sh` asserts the same fields in the built image.

## Preinstalled applications

Each file in `install-app/` installs one thing, and `run.sh` executes every one
of them. Adding an application means adding a script there; nothing else needs
to be registered.

| Script | Installs |
|---|---|
| `curl.sh` | `curl` |
| `cargo.sh` | Rust toolchain (`cargo`, `rustc`) |
| `git.sh` | `git`, plus `openssh-client` and `ca-certificates` from its recommends |
| `make.sh` | `make` |
| `unzip.sh` | `unzip` |
| `xz.sh` | `xz` |
| `node-js.sh` | Node.js 24 via nvm, linked into `/usr/local/bin` |
| `python.sh` | `python3` and `python`, `pip`, `venv` |

`git` is a hard dependency of the other three rather than a convenience: pip
aborts a VCS requirement with `Cannot find command 'git'`, and npm fails one
with `spawn git: ENOENT`, so an image shipping both package managers without
git cannot install a large part of their ecosystems. `git.sh` keeps apt's
recommended packages because `openssh-client` arrives only that way — without
it `git clone git@github.com:...` fails with `ssh: not found` while https keeps
working, which is easy to miss until someone clones a private repository.

### Python and PEP 668

Ubuntu marks its Python as externally managed (PEP 668), which makes pip refuse
any install outside a virtual environment. `python.sh` removes that marker, so
`pip install` works directly against the system environment.

The trade-off is deliberate: the guard protects a long-lived system from pip
fighting dpkg, while this image exists to run code users install, and a
container can simply be rebuilt. `python3 -m venv` still works for anyone who
wants isolation, and `scripts/image-smoke-test.sh` asserts both the lifted
restriction and a working `venv`.

Note that `python.sh` keeps apt's recommended packages, unlike the other
installers. For Python those recommends carry `python3-dev` and the C headers,
which is what lets pip build extensions with a C part.

## CI gate

`scripts/check.sh` is the gate, and CI runs exactly the same thing
(`sh scripts/check.sh --strict`), so a local pass means a CI pass:

| Check | Tool |
|---|---|
| shell syntax (interpreter read from the shebang) | `bash -n` / `sh -n` |
| shell formatting | `shfmt -i 4 -ci` |
| shell linting | `shellcheck --severity=warning` |
| workflow linting, including embedded `run:` scripts | `actionlint` |
| Dockerfile linting | `hadolint` (rules in `.hadolint.yaml`) |
| secret scanning | `gitleaks` |
| branding and tag agreement | `scripts/check-branding.sh` |
| script unit tests | `tests/run.sh` |
| DCO sign-off (`DCO_RANGE` set, as in CI) | `scripts/check-dco.sh` |

Without `--strict`, a missing tool is a warning rather than a failure, so the
gate is usable from a plain checkout; CI installs every tool at a pinned version
and checksum (`.github/actions/install-linters`) and runs `--strict`.

The `image` job then builds the image and runs `scripts/image-smoke-test.sh`
against it, which asserts the branding files really match the repository, the
ZGS keyring exists and the source verifies, and the preinstalled tools are on
`PATH` — including Node.js from a non-login shell, which nvm alone does not
provide.

### DCO sign-off

Every commit in a pull request must carry

```
Signed-off-by: Your Name <you@example.com>
```

matching the commit's author. That is the [Developer Certificate of
Origin](https://developercertificate.org/): the trailer is the author's
statement that they have the right to contribute the change. Git writes it for
you with `git commit -s`; `git rebase --signoff <base>` adds it to commits
already made.

`scripts/check-dco.sh` verifies this and runs as its own `DCO` job in CI. The
check reads trailers through git's own parser rather than grepping the message,
so a `Signed-off-by:` mentioned in prose is not accepted as a signature, and a
signature naming anyone other than the author is rejected.

The scope is the commits a pull request **adds** (`<merge-base>..HEAD`), never
the whole history: several commits that predate this policy carry no trailer,
and rewriting published history to add one is not worth doing. Merge commits are
exempt. Run it locally against any range:

```bash
sh scripts/check-dco.sh origin/main..HEAD
```

Setting `DCO_RANGE` makes `scripts/check.sh` run the same check as part of the
gate; without it the gate skips DCO, because a plain local run has no meaningful
base to compare against.

#### Adding the sign-off automatically

A `commit-msg` hook in [`.githooks/`](.githooks/commit-msg) writes the trailer
for you. Enable it once per clone:

```bash
sh scripts/install-hooks.sh     # git config core.hooksPath .githooks
```

`core.hooksPath` is local configuration — a clone or a fetch does not carry it,
so every checkout opts in once. `sh scripts/install-hooks.sh --off` restores
git's default.

The hook adds a sign-off when the message has none, does nothing when it already
matches the author, and **refuses the commit** when the only sign-off names
somebody else. Appending a second line in that case would produce a commit that
looks co-signed while `scripts/check-dco.sh` rejects it anyway, so the failure is
surfaced while the message is still editable instead of minutes later in CI.

Hooks are local and `git commit --no-verify` bypasses them, which is why CI
enforces the same rule regardless — the hook is a convenience, not the check.

## CIBuild and the release mirror

| Workflow | Trigger | Does |
|---|---|---|
| [`ci.yml`](.github/workflows/ci.yml) | pull request, push to `main` | gate + DCO + build + smoke test, **nothing pushed** |
| [`cibuild.yml`](.github/workflows/cibuild.yml) | `v*` tag, manual | build, push to GHCR **and Docker Hub**, publish a **draft** release |
| [`release-mirror.yml`](.github/workflows/release-mirror.yml) | release `published` | retag the released digest as `latest`, `X`, `X.Y` on both registries |

A push to `main` verifies and nothing more: it builds the image and runs the
smoke test, but pushes no image and creates no release. Publishing is a
deliberate act — push a `vX.Y.Z` tag, or run CIBuild by hand — so a version tag
appears once, at the moment it is released, instead of being re-pushed on every
merge.

Images go to `ghcr.io/zitzhen/zhento-docker` and are always pushed under
`sha-<commit>` and `<version>`. The release carries the image digest, a
`docker save` archive, an SBOM and `SHA256SUMS`.

`release-mirror` does not rebuild anything: it copies the digest recorded by the
release to the moving tags with `buildx imagetools create`, so `latest` always
points at bytes that passed the smoke test. Pre-releases only get their exact
version tag. The workflow fails if the digest recorded in the release disagrees
with the registry, which is how a moved tag is caught.

### Docker Hub

The same image is published to Docker Hub as
`docker.io/oliverzhen/zhento`, in one build rather than a second one:

| Registry | Reference |
|---|---|
| GHCR (canonical) | `ghcr.io/zitzhen/zhento-docker` |
| Docker Hub (mirror) | `docker.io/oliverzhen/zhento` |

Both repositories receive `sha-<commit>` and `<version>` from the **same**
`build-push-action` push, and `release-mirror` appends `latest`, `X` and `X.Y`
to both in a single `imagetools create` call. A single build and a single copy
are what makes the digests identical; verifying that is part of the pipeline,
not an assumption:

- the build job reads all four tags back and fails unless each one resolves to
  the digest `scripts/image-smoke-test.sh` verified;
- `release-mirror` reads every tag in both registries back the same way.

Because the two registries serve one manifest, `docker pull` of either
reference yields the same image, and the digest recorded in the release
(`.digest`, and `digest` in the JSON record) applies to both. Docker Hub is
listed separately as a `mirrors` entry in the release record; it is never
written as the canonical `image`.

Both destinations are defined in `scripts/docker-hub.sh`. That is deliberate: the
namespace, the repository and the account the token belongs to are one fact, and
a hard-coded copy in a workflow is how a release ends up pushed under the wrong
name. The account is `oliverzhen`; changing it means a new token, so the script
is the only place to edit.

Docker Hub is optional for the pipeline's own sake. The token is the
`DOCKER_KEY` secret; without it:

- the build still publishes to GHCR, and says in the log and the run summary
  that Docker Hub was skipped;
- `release-mirror` still promotes GHCR, and warns in the summary that Docker Hub
  was **not** updated;
- the release record simply carries no mirror.

A fork therefore runs the whole pipeline without the secret. A repository that
is meant to publish must have it set, or the release will be half a mirror.

### Required secrets and settings

Nothing needs to be configured for the workflows themselves: they use the
automatic `GITHUB_TOKEN`. Docker Hub is the one exception:

| Secret | Used by | Contents |
|---|---|---|
| `DOCKER_KEY` | `cibuild.yml` (via `build-image.yml`), `release-mirror.yml` | Docker Hub personal access token for the `oliverzhen` account, scope **Read & Write** |

Create it under Docker Hub → *Account settings → Personal access tokens*, then
store it with:

```bash
gh secret set DOCKER_KEY --repo zitzhen/zhento-docker
```

The token needs `Read & Write` because the pipeline pushes manifests and copies
between tags inside the repository; a read-only token fails at the login's first
push. An account password is deliberately not used: a token can be revoked
without touching the account, and it is scoped to what it can do.

The `zhento` repository on Docker Hub must allow the token to write to it. A new
repository is created by the first push when the account has that enabled;
otherwise create it once (private or public, either works) before tagging a
release.

### Branch protection

`main` is protected by a repository ruleset (`main protection`), not by classic
branch protection, so it is managed under *Settings → Rules → Rulesets*:

| Rule | Effect |
|---|---|
| `deletion` | `main` cannot be deleted |
| `non_fast_forward` | no force push; history is not rewritten |
| `pull_request` | every change lands through a pull request |
| `required_status_checks` | `Gate`, `DCO` and `Build image / Build and verify image` must pass, against a branch that is up to date with `main` |

The ruleset has **no bypass actors**, so nobody — including a maintainer — can
push to `main` directly or skip a required check. Emergency changes therefore go
through a pull request like any other.

If a push to GHCR fails with a permissions error, the package namespace needs to
allow the repository to write: *Settings → Actions → General → Workflow
permissions* must allow read and write access, and the `zhento-docker` package
under *Packages* must be linked to this repository.

## ZGS software source

`add-zgs-source/add-zgs-source.sh` installs the ZGS signing key
(`apt-key.asc`, bundled next to it) to `/etc/apt/keyrings/zgs.gpg` and writes a
deb822 definition to `/etc/apt/sources.list.d/zgs.sources`:

```
Types: deb
URIs: https://apt.zitzhen.cn
Suites: stable
Components: main
Architectures: amd64
Signed-By: /etc/apt/keyrings/zgs.gpg
```

The Dockerfile runs it before `install-app/`, so applications can be installed
from ZGS. It installs `gpg` and `ca-certificates` if the base image lacks them,
retires a legacy one-line `zgs.list` into `zgs.list.bak`, and refreshes the
index (`--no-update` skips that). It fails if the source does not verify, so a
broken key or an unreachable host stops the build instead of shipping an image
whose source silently does nothing.

Keeping `apt-key.asc` in the repository makes the build independent of
`apt.zitzhen.cn` being reachable; refresh it when the ZGS key rotates:

```bash
curl -fsSL https://apt.zitzhen.cn/apt-key.asc -o add-zgs-source/apt-key.asc
```

Note the key is scoped to this source through `Signed-By`, not added to
`/etc/apt/trusted.gpg.d/`, so it cannot vouch for any other repository.
