# zhento-docker
zhentoOS's Docker image

## Layout

- `install-app/` — runner (`run.sh`) plus one `*.sh` per preinstalled application;
  every script in the directory is executed during the build.
- `add-zgs-source/` — registers [ZGS](https://apt.zitzhen.cn), the ZIT General
  Software Source, as a default apt source.
- `edit-os-release/`, `edit-etc-issue/` — replace the OS branding files.
- `scripts/` — the release tooling: the repository gate, version resolution,
  the image smoke test and the release manifest writer.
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
| `node-js.sh` | Node.js 24 via nvm, linked into `/usr/local/bin` |
| `python.sh` | `python3` and `python`, `pip`, `venv` |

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

Without `--strict`, a missing tool is a warning rather than a failure, so the
gate is usable from a plain checkout; CI installs every tool at a pinned version
and checksum (`.github/actions/install-linters`) and runs `--strict`.

The `image` job then builds the image and runs `scripts/image-smoke-test.sh`
against it, which asserts the branding files really match the repository, the
ZGS keyring exists and the source verifies, and the preinstalled tools are on
`PATH` — including Node.js from a non-login shell, which nvm alone does not
provide.

## CIBuild and the release mirror

| Workflow | Trigger | Does |
|---|---|---|
| [`ci.yml`](.github/workflows/ci.yml) | pull request | gate + build + smoke test, nothing pushed |
| [`cibuild.yml`](.github/workflows/cibuild.yml) | push to `main`, `v*` tag, manual | build, push to GHCR, publish a **draft** release |
| [`release-mirror.yml`](.github/workflows/release-mirror.yml) | release `published` | retag the released digest as `latest`, `X`, `X.Y` |

Images go to `ghcr.io/zitzhen/zhento-docker` and are always pushed under
`sha-<commit>` and `<version>`. The release carries the image digest, a
`docker save` archive, an SBOM and `SHA256SUMS`.

`release-mirror` does not rebuild anything: it copies the digest recorded by the
release to the moving tags with `buildx imagetools create`, so `latest` always
points at bytes that passed the smoke test. Pre-releases only get their exact
version tag. The workflow fails if the digest recorded in the release disagrees
with the registry, which is how a moved tag is caught.

### Required secrets and settings

Nothing needs to be configured: both workflows use the automatic
`GITHUB_TOKEN`. For the gate to actually block merges, mark **Gate** as a
required status check on `main`.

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
