# docker_homelab

Docker Compose stacks for a small homelab, deployed by [Doco-CD](https://doco.cd) from
this repo (GitOps: a merge to `main` is a deploy). Everything here is meant to be
reusable: nothing in the repo is specific to one site. Host names, domains, addresses
and secrets live outside git.

> **Coming from the Komodo video?** That setup (Komodo for deploys, Cicada for secrets) is
> preserved at the [`komodo` tag](../../tree/komodo). `main` has since moved to Doco-CD and
> 1Password.

## Hosts

The stacks are split across two Docker hosts by role:

- **Home automation host** (Doco-CD target `home-automation`): Home Assistant, Z-Wave JS,
  Matter, Music Assistant, Mosquitto, the camera inbox (FTP uploads, copied to B2).
- **Management host** (target `management`): 1Password Connect, Grafana, VictoriaMetrics,
  vmagent, VictoriaLogs, Uptime Kuma, Homepage.

Some stacks (doco-cd, traefik, backrest, heartbeat, host-metrics, vector) run on both
hosts from the same folder. Which stacks run where is listed in
`doco-cd/deploy/.doco-cd.<target>.yaml`.

## Conventions

**Deploys.** Each host runs its own Doco-CD (`doco-cd/compose.yaml`). It polls `main`
every minute and deploys the stacks in its target's deploy config, including itself, so
a Doco-CD update is a deploy like any other. There is no UI and no inbound webhook:
change something by merging a PR. Failed deploys and polls, and containers Doco-CD had
to restart, go to Discord through Apprise. Image updates come through Renovate's "Image
updates" dashboard issue (see `renovate.json`).

**Pull request checks.** `.github/workflows/checks.yml` runs `docker compose config`
on every stack (overrides together with their base file), checks that the Doco-CD
deploy configs and the stack folders match, lints YAML and JSON, and fails if a PR adds
a private IP address, a home path or anything matching the `PRIVATE_PATTERNS`
repository secret (one extended regex per line, for your domain, user name and other
values that can't be written in a public repo). Renovate waits for these before it
automerges. `.github/workflows/claude-review.yml` has Claude review each PR (not
Renovate's). It signs in to the Claude API with workload identity federation (no API key):
the IDs go in repository secrets, listed at the top of that workflow.

**Per-host settings are env files on the host.** A stack's compose file uses `${VAR}`.
Doco-CD fills it from `~/docker/doco-cd/env/host.env` (TZ, USERDIR) and
`~/docker/doco-cd/env/<stack>.env`, named in the deploy config. Each compose file's
comments list the variables it needs. Homepage's config files use `{{HOMEPAGE_VAR_*}}`
placeholders, filled the same way. The env folder must be readable by others (Doco-CD
runs without capabilities, so root can't bypass permissions): directory 755, files 444.
No secrets go in these files.

**Secrets come from 1Password.** Each host has a vault (`homelab-<host>`) with one item
per stack and one field per secret. One 1Password Connect server on the management host
(`onepassword-connect/compose.yaml`) serves them; each host's Doco-CD has a token that
can read only its own vault. The deploy config names them and the compose file takes
them as Compose secrets:

```yaml
# doco-cd/deploy/.doco-cd.<target>.yaml
external_secrets:
  SOME_TOKEN: op://${OP_VAULT}/<stack>/SOME_TOKEN

# <stack>/compose.yaml
services:
  app:
    environment:
      - SOME_TOKEN_FILE=/run/secrets/SOME_TOKEN
    secrets:
      - SOME_TOKEN
secrets:
  SOME_TOKEN:
    environment: SOME_TOKEN
```

The file lands at `/run/secrets/SOME_TOKEN` (mode 0444, no trailing newline) and the
value is not in `docker inspect`. Compose refuses these secrets in a `read_only`
container. When a value changes in 1Password, Doco-CD recreates the containers that use
it. The only secrets that are host files are the bootstrap ones: Connect's credentials
file and each host's Connect token.

**Data lives under `${USERDIR:-$HOME}/docker/<stack>`** on the host, not in the repo.
Host-only config files, such as Traefik's `traefik.yaml` and `config.yaml` and vmagent's
scrape config, live there too.

**Reverse proxy.** Traefik runs on each host and routes by Docker labels. Services join
the shared external `proxy` network, which uses a fixed subnet because some addresses
are pinned:

```sh
docker network create --subnet 172.20.0.0/16 --gateway 172.20.0.1 proxy
```

Traefik is at `172.20.0.20` and the gateway is `172.20.0.1`. Admin UIs use the
`admin-allow@file` IP allowlist, which is defined in each host's Traefik `config.yaml`.

## Adding a stack

1. Add `<stack>/compose.yaml`, using `${VAR}` for anything site-specific and
   `${USERDIR:-$HOME}/docker/<stack>` for data.
2. On the host, put its values in `~/docker/doco-cd/env/<stack>.env` (mode 444).
3. If it has secrets: add an item `<stack>` to the host's vault in 1Password, one field
   per secret, and take them as Compose secrets (above).
4. Add a document for it to the host's `doco-cd/deploy/.doco-cd.<target>.yaml` (`name`,
   `working_dir`, `env_files`, `external_secrets`). Merging deploys it.

## New host

Create the vault and a Connect token for it, put the token in
`~/docker/doco-cd/secrets/op-connect-token` (mode 444, no trailing newline), write the
env files, create the `proxy` network, and start Doco-CD once by hand as described at
the top of `doco-cd/compose.yaml`. From then on it deploys everything in its target's
deploy config.
