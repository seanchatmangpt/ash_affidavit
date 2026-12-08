# ash_affidavit

[![CI](https://github.com/seanchatmangpt/ash_affidavit/actions/workflows/ci.yml/badge.svg)](https://github.com/seanchatmangpt/ash_affidavit/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/ash_affidavit.svg)](https://hex.pm/packages/ash_affidavit)
[![Hexdocs](https://img.shields.io/badge/hexdocs-ash__affidavit-blue.svg)](https://hexdocs.pm/ash_affidavit)

Elixir/Ash package around the affidavit WASM engine (Rust compiled to `wasm32-wasip1`, executed on
the BEAM through [wasmex](https://hex.pm/packages/wasmex)). `mix.exs` describes it as the
"Affidavit WASM receipt and process-mining engine for Elixir and Ash: pinned, admitted, typed
refusals; grants no authority". The engine builds and checks receipts over operation events,
mines process models from them and checks signing inputs.

This package grants no execution authority. A response is the engine's computation over exactly the
request you sent; it is not an authorization, not a DO receipt, and not a standing.

## Install

With [Igniter](https://hex.pm/packages/igniter):

```sh
$ mix igniter.install ash_affidavit
```

Manual steps: add the dependencies, then add `import_deps: [:ash_affidavit]` to `.formatter.exs`.

```elixir
def deps do
  [
    {:ash_affidavit, "~> 26.11.17"},
    {:wasmex, ">= 0.15.1 and < 0.19.0"}
  ]
end
```

Hex lists `26.10.1` as the latest published release of `ash_affidavit`, and the published Hexdocs are
for `26.10.1` too (hex.pm/packages/ash_affidavit and ash-affidavit.hexdocs.pm, probed 2026-12-08).
The snippet follows `mix.exs` at HEAD (`@version "26.11.17"`), so `~> 26.11.17` resolves only once
that version is published; `.github/workflows/release.yml` runs `mix hex.publish` on a `v*` tag when
`HEX_API_KEY` is set.

The engine is vendored in `priv/affidavit/affidavit.wasm`. Its SHA-256 pin lives in
`priv/affidavit/MANIFEST.json`; `mix ash_affidavit.vendor --check` and `mix ash_affidavit.verify`
re-check it without network access. The `artifact.url` in the manifest points at the affidavit
v26.10.5 release asset (`affidavit_version` in the manifest is `26.10.5`); the vendored file is
the source and needs no network.

## Use

In `config/config.exs`, start the pool under the application supervisor:

```elixir
config :ash_affidavit, start_pool: true, pool: [size: 2]

{:ok, %{"commitment" => c}} = AshAffidavit.call(%{"op" => "commit", "payload" => "hello"})

{:ok, assembled} =
  AshAffidavit.call(%{
    "op" => "assemble",
    "events" => [%{"event_type" => "build", "objects" => ["repo:git:main"], "payload" => "ok"}]
  })

{:ok, %{"accepted" => true}} = AshAffidavit.call(%{"op" => "verify", "receipt" => assembled["receipt"]})

AshAffidavit.ops()
#=> ["capabilities", "commit", "assemble", "verify", "mine", "conform",
#=>     "verify_signature_input", "certify_authzen_evidence",
#=>     "certify_spiffe_evidence", "jcs_canonicalize", "smt_absence_verify",
#=>     "range_proof_verify", "derive_subject_digest", "verify_signature"]
```

Without `start_pool: true`, start `AshAffidavit.Pool` yourself, or `AshAffidavit.Host`, and pass
`server: pid_or_name` to `call/2`. The op list above is `AshAffidavit.ops/0`, read at compile time
from the engine's own capability registry (`priv/affidavit/capability-registry.json`).

## Outcomes

`call/2` keeps four outcomes distinct:

| result | meaning |
|---|---|
| `{:ok, map}` | engine answered `"ok" => true` |
| `{:refused, %AshAffidavit.Refusal{}}` | bad input (`bad_field`, `missing_field`, `too_deep`, ...), or host refusal (digest pin, import surface, oversize request, saturation) |
| `{:trap, %AshAffidavit.Refusal{}}` | engine or host failed at run time; the host recycles the instance |
| `{:unsupported, %AshAffidavit.Refusal{}}` | unknown op, or an engine error code this library does not know |

## Engine admission

Before any instance exists the engine bytes are judged by `AshAffidavit.EngineLoad.admit/2` in
this order: SHA-256 against the manifest pin, compile, import surface, required exports
(`af_alloc`, `af_call`, `af_free`, `af_abi_version`, `memory`). The import surface is the
`host_abi.imports` rows of `MANIFEST.json`, all from `wasi_snapshot_preview1` (at HEAD:
`environ_get`, `environ_sizes_get`, `fd_write`, `proc_exit`, `random_get`). Requests are capped at
16 MiB (`AshAffidavit.ABI.max_request_bytes/0`).

## Provenance of the code

Two projections, each from RDF, each pinned in `consumer-pack.pin`:

- `lib/ash_affidavit/{abi,wasm_config,engine_load,host,pool}.ex`, the two `vendor`/`verify` Mix tasks
  and `priv/affidavit/MANIFEST.json` come from `ontology/affidavit-binding.ttl` and
  `ontology/affidavit-contract.ttl` by the qri-consumer-binding-pack (`scripts/consume.sh`). The script
  refuses a pack export whose fingerprint differs from `pack_fingerprint` (`REFUSED:PACK_FINGERPRINT_STALE`).
- `lib/ash_affidavit/{resource,persist,verify,info}.ex`, `lib/mix/tasks/ash_affidavit.install.ex` and
  `test/ash_affidavit_composition_test.exs` come from `ontology/affidavit-extension.ttl` by the
  ash-extension-pack (`scripts/render_extension.sh`, `ggen.toml`).

Change the ontology, not the generated files. The hand-written residue, and why each file is hand-written,
is listed in `HANDWRITTEN.md`; `AGENTS.md` carries the same fence plus the test ladder for agents.

## Ash extension

```elixir
defmodule MyApp.Build do
  use Ash.Resource, domain: MyApp.Domain, extensions: [AshAffidavit.Resource]

  affidavit do
    runtime do
      timeout_ms 2_000
    end

    operation :commit
  end

  actions do
    create :record do
      accept [:name]
      change {AshAffidavit.Change.Receipt, op: :commit, request: &__MODULE__.commit_request/1}
    end
  end

  def commit_request(changeset), do: %{"payload" => Ash.Changeset.get_attribute(changeset, :name)}
end
```

The engine response is stored at `changeset.context[:affidavit]`. Any refused, trapped or
unsupported outcome fails the action with an `AshAffidavit.Error.Refused` that keeps the typed
`AshAffidavit.Refusal`. Also shipped: `AshAffidavit.Validation.Verified`,
`AshAffidavit.Calculation.Verdict`, `AshAffidavit.Type.Receipt`, `AshAffidavit.Type.ChainHash`,
`AshAffidavit.Notifier`. Read the declaration with `AshAffidavit.Resource.Info.compiled/1` or
`AshAffidavit.Resource.Declared.runtime/1` and `operations/1`. The DSL reference is
`documentation/dsls/DSL-AshAffidavit.Resource.md` (generated by Spark; CI refuses drift).

Authority stays NONE: `AshAffidavit.call/2` refuses (`:authority_escalation`) any `{:ok, _}` whose
`authority` (top level or inside `evidence`) is above NONE, so no change, validation, calculation or
notifier can carry such a response.

## Reactor and Igniter

`AshAffidavit.Reactor.Step` runs one op as a Reactor step
(`step :commit, {AshAffidavit.Reactor.Step, op: :commit}`); it exists only when Reactor is loadable, and
`reactor` and `igniter` are optional dependencies. `mix ash_affidavit.install [--target MyApp.Resource]`
adds the `wasmex` dependency, the `import_deps` entry and the formatter plugin, and with `--target`
the extension and a starter `affidavit do end` block; a second run changes nothing. Without Igniter the
task prints the manual steps. There is no upgrade task and no Reactor DSL entity yet (`HANDWRITTEN.md`).

## Typed surfaces beyond `call/2`

Hand-written modules that wrap or stand beside the generic call path (each ledgered in `HANDWRITTEN.md`):

| module | what it does |
|---|---|
| `AshAffidavit.Ops` | one typed function plus a pure request builder per wasm-ABI op (`assemble`, `mine`, `conform`, the two `certify_*` ops, `jcs_canonicalize`, `smt_absence_verify`, `range_proof_verify`); `example_request/1` returns the documented request from `priv/affidavit/op-examples.json` |
| `AshAffidavit.Signing`, `AshAffidavit.Signing.Keys` | `verify_signature/4`, `derive_subject_digest/3`, `verify_certified_receipt/4` over the engine's signing ops; JWKS loading with per-algorithm structural key checks |
| `AshAffidavit.ChainVerifier` | `verify_settlement/1`: detached Ed25519 signature and pre-image chain verifier (host-side, no engine call) |
| `AshAffidavit.Recovery` | pure passkey recovery coordinator: `enroll/1`, `verify_break_glass_quorum/1`, `offboard/2` (commitment structure and quorum only; no WebAuthn ceremony) |
| `AshAffidavit.Dossier.{Common,CycloneDx,Vex,Oscal,Fria,Seal,FmamPort}` | dossier builders that refuse with a typed `AshAffidavit.Refusal` on the first missing or bad field |
| `AshAffidavit.Engine` | the engine seam: `config :ash_affidavit, :engine` selects the implementation (default `AshAffidavit.call/2`); resolves registry bytes at compile time |

`FMAM_POPCORN=1` selects a pure-Elixir compile profile in `mix.exs`: no `wasmex`, and the host, pool,
ABI and Mix-task files are excluded from the build (see `lib/ash_affidavit/engine.ex`).

## Configuration

Read by `AshAffidavit.WasmConfig` (defaults from its `@defaults`):

| key | meaning |
|---|---|
| env `AFFIDAVIT_WASM_PATH`, or `config :ash_affidavit, :wasm_path` | engine path; default is the vendored file (the digest pin applies to the vendored path) |
| `config :ash_affidavit, start_pool: true, pool: [size: n]` | start `AshAffidavit.Pool` under the application supervisor |
| `config :ash_affidavit, <limit>: pos_integer` | resource limits: `timeout_ms` (5000), `max_queue` (64), `memory_limit_bytes`, `recycle_bytes`, `max_response_bytes`, `fuel`, `fuel_per_ms`, `instantiate_fuel`, `table_elements`, `instances`, `tables`, `memories` |
| `config :ash_affidavit, :engine` | engine implementation module for the `AshAffidavit.Engine` seam (default `AshAffidavit.call/2`) |

## Development

Toolchain is pinned in `.tool-versions` (Elixir 1.20.3 / OTP 28, Erlang 28.3). `mix.exs` defines the
aliases `format` (`format --migrate`), `credo` (`credo --strict`), `sobelow` (`sobelow --skip`),
`spark.formatter`, `spark.cheat_sheets` and `docs`; there is no Justfile. CI
(`.github/workflows/ci.yml`) runs the same gates: format check, compile with warnings as errors,
credo, sobelow, dialyzer, `docs --warnings-as-errors`, Spark drift check, `hex.audit`/`deps.audit`,
a package-closure check, `ash_affidavit.verify` and the test suite against the real pinned wasm.

Regenerate the host with `scripts/consume.sh` and the extension with `scripts/render_extension.sh`
(`--check` proves the render equals the tree). Test files live under `test/` (Chicago-style, no mocks).

Licensing follows REUSE: `REUSE.toml` and `LICENSES/MIT.txt` sit at the root, and
`.github/workflows/reuse.yml` runs `fsfe/reuse-action`. The `README.md` at HEAD also carries a REUSE
badge; `api.reuse.software` renders that badge as "unregistered" for this repository (probed
2026-12-08), so this draft leaves the badge out.

## Documentation

`documentation/tutorials/getting-started.md`, `documentation/topics/outcomes.md`,
`docs/diataxis/` (tutorials, how-to, reference, explanation; map at `docs/diataxis/README.md`),
`usage-rules.md` with `usage-rules/{setup,outcomes,testing}.md`, and `HANDWRITTEN.md`,
`CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md`. Release and review records sit under `docs/jira/`
and `docs/sjira/`; `receipts/` holds lane receipts.

## Repository status

| item | value |
|---|---|
| as-of commit | `3171ac9` (`3171ac91a04d998973abf195414409cf0a82d593`) |
| branch | `main` (remote `https://github.com/seanchatmangpt/ash_affidavit.git`) |
| primary language | Elixir (`.ex`), 5774 lines: `git ls-files '*.ex' \| xargs wc -l` |
| active source lines | 10004 in `.ex` + `.exs`: `git ls-files '*.ex' '*.exs' \| xargs wc -l` |
| last commit | 2026-12-05 (`chore: preserve in-flight work (sweep 2026-12-05)`); `README.md` last changed 2026-12-03 |
| status | active |
| evidence | HEAD commit is three days before this sweep (2026-12-08); `lib/` and `test/` both last changed 2026-12-05 |
