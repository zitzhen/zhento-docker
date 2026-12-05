# zhento-docker
zhentoOS's Docker image

## Layout

- `install-app/` — runner (`run.sh`) plus one `*.sh` per preinstalled application;
  every script in the directory is executed during the build.
- `add-zgs-source/` — registers [ZGS](https://apt.zitzhen.cn), the ZIT General
  Software Source, as a default apt source.
- `edit-os-release/`, `edit-etc-issue/` — replace the OS branding files.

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
