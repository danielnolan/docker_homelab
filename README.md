# docker_homelab

Docker Compose stacks for a small homelab, deployed by [Komodo](https://komo.do).
Everything here is meant to be reusable: nothing in the repo is specific to one
site. Host names, domains, addresses and secrets live outside git.

## Hosts

The stacks are split across two Docker hosts by role:

- **Home automation host**: Home Assistant, Z-Wave JS, Matter, Music Assistant, Mosquitto.
- **Management host**: Komodo Core, Cicada, Grafana, VictoriaMetrics, vmagent,
  VictoriaLogs, Uptime Kuma, Homepage.

Some stacks (traefik, backrest, heartbeat, host-metrics, vector, cicada-periphery) run on both
hosts as separate Komodo stacks using the same folder, such as `traefik` and `traefik-<host>`.
The stack's comments say which host it belongs on.

## Conventions

**Per-host settings come from Komodo.** A stack's compose file uses `${VAR}`. Komodo
fills it from the stack's Environment, which can use Komodo variables such as
`[[CUSTOM_DOMAIN]]` and `[[TZ]]`. Each compose file's comments list the variables it
needs. Homepage's config files use `{{HOMEPAGE_VAR_*}}` placeholders, filled the same way
through the stack's env.

**Secrets are files from [Cicada](https://docs.mogh.tech/cicada).** Cicada Core runs on
the management host. A Cicada Periphery agent on each host writes each stack's secrets to
a tmpfs folder, `/run/cicada/<stack>`. The stack mounts it read-only:

```yaml
volumes:
  - ${SECRETS_DIR}:/run/secrets:ro   # SECRETS_DIR=/run/cicada/<stack>, set in Komodo
environment:
  - SOME_TOKEN_FILE=/run/secrets/SOME_TOKEN
```

No secret goes in git, in a compose file or in a Komodo env. The Periphery agent restarts
a container when its secrets change (`CICADA_HOOKS`). The few bootstrap secrets that
Cicada and Komodo need before Cicada is up are files on the host. See
`cicada/compose.yaml` and `komodo/compose.yaml` for them.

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

**Deploys.** A push to `main` triggers Komodo, which deploys the stacks tagged
`auto-deploy`. `komodo` and `cicada` are not tagged and are deployed by hand. Image
updates come through Renovate's "Image updates" dashboard issue (see `renovate.json`).

**Moving to Doco-CD.** The home automation host is deployed by [Doco-CD](https://doco.cd)
instead of Komodo; the management host follows. Per host, one Doco-CD polls `main` every
minute and deploys the stacks listed in `doco-cd/deploy/.doco-cd.<target>.yaml`, including
itself. Per-host values come from `~/docker/doco-cd/env/host.env` and `<stack>.env` on the
host. Secrets come from 1Password (one vault per host) through the Connect server on the
management host, as Compose secrets in `/run/secrets`. Failed deploys go to Discord through
Apprise. See `doco-cd/compose.yaml` (including first start on a new host) and
`onepassword-connect/compose.yaml`.

## Adding a stack

1. Add `<stack>/compose.yaml`, using `${VAR}` for anything site-specific and
   `${USERDIR:-$HOME}/docker/<stack>` for data.
2. Create the Komodo stack: server, this repo, run directory `<stack>`, its env, and the
   `auto-deploy` tag.
3. If it has secrets: in Cicada, create the `<host>/<stack>` environment and give the host's
   device access to it. Then add the mount (and a hook, if the secret is read only at start)
   to that host's `cicada-periphery` stack env, and set `SECRETS_DIR` in the new stack.
