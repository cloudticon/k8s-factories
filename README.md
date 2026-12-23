# k8s-factories

Generic building blocks for [ct](https://github.com/cloudticon/ct) packages: apps, config, secrets, probes, exposure through Gateway API, network policy. Nothing here assumes a particular cluster; cluster-specific choices (which Gateway, which secret store) are set once by a platform layer.

```ts
import { app, config, env, expose, policy, probe, secret, useGateway } from "github.com/cloudticon/k8s-factories@v1.0.0";

useGateway({ name: "public", namespace: "gateway" });          // once per platform / package

const cfg = config("env", Values.env);                          // hashed name: a change rolls the pods
const db = secret("db", { keys: ["DATABASE_URL"] });

const api = app.web({
  name: "api", image: Values.image, args: ["api"], ports: { http: 3000 },
  env: { DATABASE_URL: db.key("DATABASE_URL") }, envFrom: [cfg],
  probes: probe.http("/health"), resources: "small",
  scaling: { min: 2, max: 5 },                                   // HPA + PDB, no fixed replicas
});
const worker = app.worker({ name: "worker", image: Values.image, args: ["worker"], singleton: true });
app.job({ name: "migrate", image: Values.image, args: ["migrate"] });

expose.http({ name: "app", hosts: [Values.host], routes: { "/api": api, "/": api } });
policy.allow(worker, { namespace: "gateway" }).to(api, "http");   // keep the Gateway in
```

## Building blocks

| Block | Renders |
|---|---|
| `app.web` | Deployment (RollingUpdate, `maxUnavailable: 0`), Service for named `ports`, HPA + PDB with `scaling`, PDB with `replicas > 1` |
| `app.worker` | Deployment; `singleton: true` = one pod, `Recreate` |
| `app.job` / `app.cron` | Job / CronJob (`restartPolicy: Never`, `concurrencyPolicy: Forbid` by default) |
| `app.stateful` | StatefulSet with one volume claim per path in `storage`, headless Service |
| `config(name, data)` | ConfigMap with a content hash in its name; use in `envFrom` or `.key("X")` |
| `secret(name, {keys, remote, template})` | nothing by default (the Secret exists); a `SecretSource` set with `useSecretSource` creates what delivers it. `.key("X")` is checked against `keys` |
| `env.secret / env.config / env.field / env.secretRef / env.configRef` | env and envFrom entries |
| `probe.http / probe.tcp / probe.exec` | startup + readiness + liveness with sane timings |
| `vol.emptyDir / vol.config / vol.secret / vol.claim` | pod volumes, keyed by mount path |
| `expose.http` | Gateway API `HTTPRoute` (longest prefix first) to the Gateway from `useGateway` or `gateway` |
| `expose.ingress` | `Ingress` for clusters without Gateway API |
| `policy.allow(a, { namespace: "gateway" }).to(c, "http")` | NetworkPolicy: only `a` and pods of namespace `gateway` reach `c`'s port. An exposed app must allow its Gateway / Ingress controller |
| `patch` (on every app) | deep merge into `workload` and `service` (factory arguments: spec fields at top level), `pod`, `container`; lists of named items (containers, env, ports, volumes) merge by `name`; `null` removes a field (switching `strategy.type` to `Recreate` needs `rollingUpdate: null`) |

Defaults: pods run with `runAsNonRoot` and `RuntimeDefault` seccomp (images whose `USER` is a name need `runAsUser: <uid>`; stateful apps get `fsGroup` so their volumes are writable), containers drop all capabilities and disallow privilege escalation (`securityContext: false` turns this off for images that must run as root). Output is deterministic: maps are emitted in key order; `env` keeps the order you write, so `$(VAR)` can use earlier variables. Probes must use one of the app's port names, `scaling` needs `resources.requests`, and `useGateway` / `useSecretSource` must run before the `expose` / `secret` calls they affect.

## Options

A factory takes only the options below. An option it does not know, a missing required one or a value of the wrong type stops the render, with the path of the option and the place of the call:

```ts
app.web({ name: "a", image: "x", replcas: 3 });
```

```
Error: main.ct:3:8: replcas: unknown field "replcas" [invalid-input]
    ...
    at main.ct:3:8
  hint: did you mean "replicas"?
```

This also covers the fields inside `resources`, `probes` (`startup`, `readiness`, `liveness`), `scaling`, `metrics`, `storage`, `routes`, `gateway`, the four parts of `patch` and the `defaults` of a platform. Not checked here: the fields inside each part of `patch`, inside a volume and inside a single probe; they go to the manifest and ct validates them there. Numbers are integers, except quantities in `resources`. `null` is an error too (leave the option out, or write `value ?? undefined`), with four exceptions: inside a part of `patch` it removes a field, in `env` it leaves the variable out, in a quantity of `resources` it leaves the quantity out, and in an option of an app from a `createPlatform` with `defaults` it removes the platform's default (without `defaults` it is an error as everywhere else).

The TypeScript types (`AppBase`, `HttpExpose`, `PlatformConfig`, ...) come from the same schemas.

### Every `app.*`

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `image` | string | required |
| `command`, `args` | string[] | the image's own |
| `ports` | port name → number | none; the Service exposes the same names |
| `env` | variable → string, number, boolean, `env.secret` / `env.config` / `env.field` or `null` | none |
| `envFrom` | list of `config()`, `secret()`, `env.secretRef`, `env.configRef` | none |
| `probes` | `{ startup?, readiness?, liveness? }`, e.g. from `probe.http` | none |
| `resources` | `"small"`, `"medium"`, `"large"` or `{ requests?, limits? }` | none |
| `volumes` | mount path → volume, e.g. from `vol.*` | none |
| `labels` | string → string | only `app: <name>` |
| `annotations` | string → string, on the workload object | none |
| `podAnnotations` | string → string | none |
| `imagePullSecrets` | string[] | none |
| `serviceAccount` | string | the namespace's default |
| `securityContext` | `false` turns the hardening off | hardening on |
| `runAsUser` | integer | the image's user |
| `fsGroup` | integer | none; `app.stateful`: `runAsUser`, else 1000 |
| `metrics` | `{ port, path? }`, `port` is a name from `ports`; no effect on `app.job` and `app.cron` | none; `path`: `/metrics` |
| `patch` | `{ workload?, pod?, container?, service? }`, any fields inside | none |

### `app.web`, also

| Option | Type | Default |
|---|---|---|
| `replicas` | integer; not together with `scaling` | 1 |
| `scaling` | `{ min, max, cpu?, memory? }`, `cpu` and `memory` in % of the request | none; `cpu`: 80 when neither is set |

### `app.worker`, also

| Option | Type | Default |
|---|---|---|
| `replicas` | integer | 1 |
| `singleton` | boolean: exactly one pod, `Recreate` | `false` |

### `app.job`, also

| Option | Type | Default |
|---|---|---|
| `backoffLimit` | integer | 6 |
| `activeDeadlineSeconds` | integer | none |
| `ttlSecondsAfterFinished` | integer | none |

### `app.cron`: the options of `app.job`, also

| Option | Type | Default |
|---|---|---|
| `schedule` | string | required |
| `timeZone` | string | the cluster's |
| `concurrencyPolicy` | `"Allow"`, `"Forbid"`, `"Replace"` | `"Forbid"` |

### `app.stateful`, also

| Option | Type | Default |
|---|---|---|
| `storage` | mount path → size (`"1Gi"`) or `{ size, storageClass?, accessMode? }` | required; `accessMode`: `ReadWriteOnce` |
| `replicas` | integer | 1 |

### `expose.http` and `expose.ingress`

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `hosts` | string[] | required |
| `routes` | path prefix → app or `{ app, port }` | required; an app alone: its first port by name |
| `gateway` (`expose.http` only) | `{ name, namespace?, sectionName? }` | the one from `useGateway` or `createPlatform` |
| `className` (`expose.ingress` only) | string | the cluster's default class |
| `annotations` (`expose.ingress` only) | string → string | none |
| `tlsSecret` (`expose.ingress` only) | string: Secret with the certificate for all `hosts` | no TLS |

### `createPlatform`

| Option | Type | Default |
|---|---|---|
| `gateway` | `{ name, namespace?, sectionName? }` | none |
| `secrets` | `SecretSource` | `existing` |
| `monitoring` | `MonitoringSource` | `noMonitoring` |
| `defaults` | the options of every `app.*`, all optional | none |

## Platform and adapters

Cluster-specific choices live in one `createPlatform` call; adapters ship under `adapters/`:

```ts
import { createPlatform, secret, expose } from "github.com/cloudticon/k8s-factories@v1.0.0";
import { infisical, serviceMonitor } from "github.com/cloudticon/k8s-factories@v1.0.0/adapters";

const { app } = createPlatform({
  gateway: { name: "public", namespace: "gateway" },
  secrets: infisical({ authRef: { name: "krs-auth", namespace: "infisical" }, project: "quokka", environment: "prod" }),
  monitoring: serviceMonitor({ interval: "30s" }),
  defaults: { imagePullSecrets: ["ghcr"], resources: "small" },   // merged under every app
});

const db = secret("db", {
  keys: ["username", "password"],
  template: { DATABASE_URL: (k) => `postgres://${k.username}:${k.password}@pg-rw.databases:5432/app` },
});
const api = app.web({ name: "api", image: Values.image, ports: { http: 3000 },
  env: { DATABASE_URL: db.key("DATABASE_URL") }, metrics: { port: "http" } });
```

| Adapter | Kind | Notes |
|---|---|---|
| `infisical(opts)` | `SecretSource` | one `InfisicalStaticSecret` per `secret()`; folder `/<remote>` (or `path`); without keys/template the whole folder is copied; templates become `{{ .KEY.Value }}` |
| `externalSecrets({ store, key?, refreshInterval? })` | `SecretSource` | one `ExternalSecret` (v1) per `secret()`; `keys` → properties of the remote key, otherwise `dataFrom.extract`; templates use engine v2 (`{{ .key }}`) |
| `serviceMonitor({ interval?, labels? })` | `MonitoringSource` | one Prometheus Operator `ServiceMonitor` per app with `metrics` |
| `existing` (core, default) | `SecretSource` | the Secret already exists; templates are an error |

Your own adapter is an object with `provide(need)`: `SecretSource` gets `{ name, remote, keys?, template? }`, `MonitoringSource` gets `{ app, port, path }`. The adapters' custom resources are written with untyped `resource()` (ct checks their metadata only) until their CRDs are in `cloudticon/crds`. Adapters are versioned with the library for now.

## Versions

The library imports `github.com/cloudticon/k8s@v1.36.1` (the oldest supported Kubernetes minor) and `github.com/cloudticon/crds/gateway-api@v1.7.1`; `ct lock` unifies `cloudticon/k8s` with the version your package imports. Lock needs your package to import `cloudticon/k8s` at a tag (not `@master`).

## Tests

`test/run.sh` renders every `test/cases/*/main.ct` with ct and compares with `expected.yaml`, or checks that the render fails with every line of `expected-error.txt`. `UPDATE=1 test/run.sh` rewrites the `expected.yaml` files. `K8S_DIR=<dir> test/run.sh` runs against a local checkout of `cloudticon/k8s` instead of the imported tag; it is copied to a temporary package cache, yours stays as it is. The factories need `defineFactory` from `cloudticon/k8s`, which v1.36.1 does not have yet, so until the import moves to a newer tag the tests need `K8S_DIR`. Needs `ct` on PATH.
