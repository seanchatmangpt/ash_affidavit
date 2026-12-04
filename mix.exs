# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

defmodule AshAffidavit.MixProject do
  @moduledoc false
  use Mix.Project

  @version "26.11.17"
  @name "AshAffidavit"
  @description "Affidavit WASM receipt and process-mining engine for Elixir and Ash: pinned, admitted, typed refusals; grants no authority"
  @github_url "https://github.com/seanchatmangpt/ash_affidavit"
  @docs_url "https://hexdocs.pm/ash_affidavit"
  @maintainer "Sean Chatman <xpointsh@gmail.com>"

  def project do
    inject_registry_sources()

    [
      app: :ash_affidavit,
      version: @version,
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      package: package(),
      deps: deps(),
      aliases: aliases(),
      elixirc_paths: elixirc_paths(Mix.env()),
      consolidate_protocols: Mix.env() == :prod,
      dialyzer: dialyzer(),
      docs: &docs/0,
      name: @name,
      source_url: @github_url,
      homepage_url: @github_url,
      description: @description
    ]
  end

  def application do
    if fmam_popcorn?() do
      # The Popcorn profile compiles no host modules, so there is no application callback to
      # start the (absent) pool.
      [extra_applications: [:logger, :crypto]]
    else
      [mod: {AshAffidavit.Application, []}, extra_applications: [:logger, :crypto]]
    end
  end

  # Dialyzer baseline. :mix is in the PLT because the mix tasks call Mix.* directly; :ex_unit because
  # test/support modules reference ExUnit callbacks. Residual suppressions live in .dialyzer_ignore.exs and
  # list_unused_filters turns a stale entry into a failure.
  defp dialyzer do
    [
      plt_add_apps: [:mix, :ex_unit],
      flags: [:no_opaque, :no_match],
      plt_local_path: "priv/plts",
      ignore_warnings: ".dialyzer_ignore.exs",
      list_unused_filters: true
    ]
  end

  # Tasks that chain through test-only modules default to :test so no MIX_ENV export is needed.
  def cli do
    [
      preferred_envs: [
        credo: :dev,
        dialyzer: :dev,
        sobelow: :dev,
        "spark.formatter": :test,
        "spark.cheat_sheets": :test
      ]
    ]
  end

  # Under FMAM_POPCORN=1 only pure Elixir compiles (the ash_a2a/ash_r2rml mechanism): the
  # generated host modules and every engine-coupled file are rejected, as are the lib/mix
  # tasks. The engine seam (`lib/ash_affidavit/engine.ex`) stays in the set.
  @popcorn_cut ~w(
    lib/ash_affidavit.ex
    lib/ash_affidavit/application.ex
    lib/ash_affidavit/abi.ex
    lib/ash_affidavit/calculation/verdict.ex
    lib/ash_affidavit/engine_load.ex
    lib/ash_affidavit/host.ex
    lib/ash_affidavit/ops.ex
    lib/ash_affidavit/pool.ex
    lib/ash_affidavit/reactor/step.ex
    lib/ash_affidavit/signing.ex
    lib/ash_affidavit/wasm_config.ex
  )

  defp fmam_popcorn?, do: System.get_env("FMAM_POPCORN") == "1"

  defp elixirc_paths(env), do: elixirc_paths(env, fmam_popcorn?())

  # The popcorn test profile compiles the pure lib plus the test support fixtures (pure DSL
  # usage) so the DSL verify path is exercisable under FMAM_POPCORN=1.
  defp elixirc_paths(:test, true), do: elixirc_paths(nil, true) ++ ["test/support"]

  defp elixirc_paths(_env, true) do
    "lib/**/*.ex" |> Path.wildcard() |> Enum.reject(&popcorn_excluded?/1)
  end

  defp elixirc_paths(:test, false), do: ["lib", "test/support"]
  defp elixirc_paths(_env, false), do: ["lib"]

  defp popcorn_excluded?(path), do: String.starts_with?(path, "lib/mix/") or path in @popcorn_cut

  # The exact bytes of the admitted priv/affidavit sources, injected into the environment for
  # every build so the compile-time readers keep receiving the file's bytes (host behavior
  # unchanged). Under FMAM_POPCORN=1 these are the caller-supplied bytes; a build where the
  # bytes are absent is refused by AshAffidavit.Engine.source_bytes/2, never served an empty
  # registry.
  @registry_sources [
    capability_registry: {"priv/affidavit/capability-registry.json", "ASH_AFFIDAVIT_REGISTRY_JSON"},
    op_examples: {"priv/affidavit/op-examples.json", "ASH_AFFIDAVIT_OP_EXAMPLES_JSON"}
  ]

  defp inject_registry_sources do
    Enum.each(@registry_sources, fn {_key, {rel, env}} ->
      path = Path.expand(rel, __DIR__)
      if File.exists?(path), do: System.put_env(env, File.read!(path))
    end)
  end

  def docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      extras: extras(),
      extra_section: "GUIDES",
      groups_for_extras: [
        Tutorials: [~r'documentation/tutorials', ~r'docs/diataxis/tutorials'],
        Topics: ~r'documentation/topics',
        "How-To Guides": ~r'docs/diataxis/how-to',
        Reference: ~r'docs/diataxis/reference',
        Explanations: ~r'docs/diataxis/explanation',
        "DSL Reference": ~r'documentation/dsls',
        "About AshAffidavit": [
          "AGENTS.md",
          "HANDWRITTEN.md",
          "CHANGELOG.md",
          "LICENSE",
          "usage-rules.md",
          ~r'usage-rules/'
        ]
      ],
      groups_for_modules: [
        API: [AshAffidavit, AshAffidavit.Refusal, AshAffidavit.ChainVerifier],
        "Ash extension": [
          AshAffidavit.Resource,
          AshAffidavit.Resource.Info,
          AshAffidavit.Dsl.Runtime,
          AshAffidavit.Dsl.Operation,
          AshAffidavit.Resource.Persist,
          AshAffidavit.Resource.Verify,
          AshAffidavit.Formatter,
          AshAffidavit.Change.Receipt,
          AshAffidavit.Validation.Verified,
          AshAffidavit.Calculation.Verdict,
          AshAffidavit.Type.Receipt,
          AshAffidavit.Type.ChainHash,
          AshAffidavit.Notifier,
          AshAffidavit.Error.Refused
        ],
        "WASM host (generated)": [
          AshAffidavit.Host,
          AshAffidavit.Pool,
          AshAffidavit.EngineLoad,
          AshAffidavit.WasmConfig,
          AshAffidavit.ABI
        ],
        "Mix tasks": ~r/Mix\.Tasks\.AshAffidavit/,
        Other: ~r/.*/
      ]
    ]
  end

  # Extras in reading order. Single files are filtered through File.exists?/1 and directories use
  # Path.wildcard/1 so a new page under documentation/ is picked up without editing this file.
  defp extras do
    existing([{"README.md", title: "Home", filename: "readme"}, "usage-rules.md"]) ++
      Path.wildcard("usage-rules/*.md") ++
      Path.wildcard("documentation/tutorials/*.md") ++
      Path.wildcard("documentation/topics/*.md") ++
      Path.wildcard("documentation/dsls/*.md") ++
      [{"docs/diataxis/README.md", title: "Documentation Map", filename: "diataxis_map"}] ++
      Path.wildcard("docs/diataxis/tutorials/*.md") ++
      Path.wildcard("docs/diataxis/how-to/*.md") ++
      Path.wildcard("docs/diataxis/reference/*.md") ++
      [
        {"docs/diataxis/reference/descriptors/README.md", title: "API Descriptors Map", filename: "descriptors_map"}
      ] ++
      (Path.wildcard("docs/diataxis/reference/descriptors/*.md") --
         ["docs/diataxis/reference/descriptors/README.md"]) ++
      Path.wildcard("docs/diataxis/explanation/*.md") ++
      existing(["AGENTS.md", "HANDWRITTEN.md", "CHANGELOG.md", "LICENSE"])
  end

  defp existing(entries) do
    Enum.filter(entries, fn
      {path, _opts} -> File.exists?(path)
      path -> File.exists?(path)
    end)
  end

  defp package do
    [
      maintainers: [@maintainer],
      licenses: ["MIT"],
      files:
        ~w(lib priv/affidavit ontology scripts consumer-pack.pin ggen.toml .formatter.exs mix.exs AGENTS.md usage-rules.md usage-rules README* LICENSE* LICENSES REUSE.toml HANDWRITTEN.md CHANGELOG* documentation),
      links: %{
        "GitHub" => @github_url,
        "Documentation" => @docs_url,
        "Changelog" => "#{@github_url}/blob/main/CHANGELOG.md",
        "REUSE Compliance" => "https://api.reuse.software/info/github.com/seanchatmangpt/ash_affidavit"
      }
    ]
  end

  defp deps do
    if fmam_popcorn?(), do: popcorn_deps(), else: full_deps()
  end

  # Popcorn profile: pure Elixir only — no wasmex (a NIF cannot ride the Popcorn beam), and
  # only the runtime deps the kept modules use.
  defp popcorn_deps do
    [
      {:ash, "~> 3.33 and >= 3.33.11"},
      {:spark, ">= 2.7.0"},
      {:splode, "~> 0.3"},
      {:jason, "~> 1.4"},
      {:telemetry, "~> 1.0"}
    ]
  end

  defp full_deps do
    [
      {:ash, "~> 3.33 and >= 3.33.11"},
      {:spark, ">= 2.7.0"},
      # Error.Refused is a Splode error; splode arrives through ash and is declared for the direct use.
      {:splode, "~> 0.3"},
      {:jason, "~> 1.4"},
      # V2611-047: >= 0.15.1 and < 0.19.0 so it co-resolves with graphlaw_ex (lock holds 0.18.1); re-lock with mix deps.update wasmex.
      {:wasmex, ">= 0.15.1 and < 0.19.0"},
      {:telemetry, "~> 1.0"},
      # Optional: only the `mix ash_affidavit.install` task needs it, and only in the consuming project.
      {:igniter, ">= 0.6.29 and < 1.0.0-0", optional: true},
      # Optional: AshAffidavit.Reactor.Step exists only when Reactor is loadable (Ash itself depends on it).
      {:reactor, "~> 1.0", optional: true},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false},
      {:ex_check, "~> 0.16", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: :dev, runtime: false},
      {:sobelow, "~> 0.13", only: :dev, runtime: false},
      {:mix_audit, "~> 2.1", only: :dev, runtime: false},
      {:git_ops, "~> 2.6", only: [:dev, :test], runtime: false},
      {:usage_rules, "~> 1.2", only: :dev}
    ]
  end

  defp aliases do
    [
      format: "format --migrate",
      credo: "credo --strict",
      sobelow: "sobelow --skip",
      "spark.formatter": "spark.formatter --extensions AshAffidavit.Resource",
      "spark.cheat_sheets": "spark.cheat_sheets --extensions AshAffidavit.Resource",
      docs: ["spark.cheat_sheets", "docs"]
    ]
  end
end
