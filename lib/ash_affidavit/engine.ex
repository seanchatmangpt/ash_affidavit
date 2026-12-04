# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
# UNSUPPORTED(generator-capability): hand-written residue; no pack template emits an engine seam.
# A HANDWRITTEN.md row is requested from the coordinator (file not owned by this lane).

defmodule AshAffidavit.Engine do
  @moduledoc """
  The engine seam: one behaviour with the one call the pure DSL needs, plus the registry
  byte-source resolver the compile-time readers use.

  Under `FMAM_POPCORN=1` the generated host modules (`AshAffidavit.Host`, `Pool`, `EngineLoad`,
  `WasmConfig`, `ABI`) are not compiled at all; pure-Elixir callers route through this module.
  On the host build the default implementation is `AshAffidavit.call/2` (which keeps the wasm
  engine), so host behavior is unchanged: `Engine.call/2` is exactly `AshAffidavit.call/2`
  unless `config :ash_affidavit, :engine` says otherwise. With no engine configured (explicitly
  `nil`, or implicitly when the host modules are not compiled), the call is refused with the
  existing typed refusal (`:host_not_started`) — never a silent success.

  Registry byte sources (`:capability_registry`, `:op_examples`) resolve in order:

    1. explicit `:sources` option or `config :ash_affidavit, :registry_sources` (a map of key
       to bytes) — this is how the Popcorn profile's caller supplies the bytes,
    2. the environment (`ASH_AFFIDAVIT_REGISTRY_JSON`, `ASH_AFFIDAVIT_OP_EXAMPLES_JSON`) —
       `mix.exs` injects the exact bytes of `priv/affidavit/*` here for every build, which is
       the "read the file" default, so host builds see the same bytes as before,
    3. nothing — `{:refused, code, message}` / `{:refused, %AshAffidavit.Refusal{}}` with code
       `:wasm_unreadable`. An empty registry is never a success.
  """

  @typedoc "The four outcomes the engine surface returns."
  @type result ::
          {:ok, map()}
          | {:refused, AshAffidavit.Refusal.t()}
          | {:trap, AshAffidavit.Refusal.t()}
          | {:unsupported, AshAffidavit.Refusal.t()}

  @doc "Seals or verifies one receipt request (any engine op request) and returns a typed result."
  @callback call(request :: map(), opts :: keyword()) :: result()

  # AshAffidavit.Refusal is defined later in the same compile pass; the reference resolves
  # before the compiler's end-of-run warning check.
  @compile {:no_warn_undefined, AshAffidavit.Refusal}

  @source_keys ~w(capability_registry op_examples)a

  @source_envs %{
    capability_registry: "ASH_AFFIDAVIT_REGISTRY_JSON",
    op_examples: "ASH_AFFIDAVIT_OP_EXAMPLES_JSON"
  }

  @doc "The source keys understood by `source_bytes/2` and `registry_bytes/2`."
  @spec source_keys() :: [atom()]
  def source_keys, do: @source_keys

  @doc """
  Resolves the raw bytes for `key` without depending on `AshAffidavit.Refusal`, so compile-time
  readers (`AshAffidavit.Refusal`, `AshAffidavit.Ops`) can call it while their own module is
  still compiling.

  Options: `:sources` (map of key to bytes; defaults to
  `config :ash_affidavit, :registry_sources`), `:env` (consult the environment, default true).
  """
  @spec source_bytes(atom(), keyword()) :: {:ok, String.t()} | {:refused, atom(), String.t()}
  def source_bytes(key, opts \\ []) when key in @source_keys and is_list(opts) do
    env = Map.fetch!(@source_envs, key)

    sources =
      Keyword.get(opts, :sources) || Application.get_env(:ash_affidavit, :registry_sources) || %{}

    cond do
      bytes = supplied(Map.fetch(sources, key)) ->
        {:ok, bytes}

      env_bytes = env_bytes(opts, env) ->
        {:ok, env_bytes}

      true ->
        {:refused, :wasm_unreadable,
         "no bytes were supplied for the #{key} source (#{env} or config :ash_affidavit, " <>
           ":registry_sources); this build has no file access, so the read is refused instead " <>
           "of serving an empty registry"}
    end
  end

  @doc "Like `source_bytes/2`, with the refusal built as the existing typed refusal."
  @spec registry_bytes(atom(), keyword()) :: {:ok, String.t()} | {:refused, AshAffidavit.Refusal.t()}
  def registry_bytes(key, opts \\ []) when key in @source_keys and is_list(opts) do
    case source_bytes(key, opts) do
      {:ok, bytes} -> {:ok, bytes}
      {:refused, code, message} -> {:refused, AshAffidavit.Refusal.new(code, message)}
    end
  end

  @doc """
  The configured engine implementation, from `config :ash_affidavit, :engine`.

  `{:ok, nil}` (explicitly disabled) and the implicit default with no host modules compiled
  both yield `nil`, which makes `call/2` refuse. The implicit default on a host build is
  `AshAffidavit` itself (its `call/2` keeps the wasm engine unchanged).
  """
  @spec impl() :: module() | nil
  def impl do
    case Application.fetch_env(:ash_affidavit, :engine) do
      {:ok, nil} -> nil
      {:ok, impl} when is_atom(impl) -> impl
      :error -> default_impl()
    end
  end

  @doc """
  Runs one request through the configured engine. With no engine configured this is refused
  with `:host_not_started` (class `:blocked_resource`, outcome `:refused`).
  """
  @spec call(map(), keyword()) :: result()
  def call(request, opts \\ []) when is_map(request) and is_list(opts) do
    case impl() do
      nil ->
        {:refused,
         AshAffidavit.Refusal.new(
           :host_not_started,
           "no engine is configured for AshAffidavit.Engine: this build compiles no wasm host " <>
             "(FMAM_POPCORN=1) and config :ash_affidavit, :engine is unset or nil"
         )}

      impl ->
        dispatch(impl, request, opts)
    end
  end

  # An impl either speaks the behaviour (`call/2`) or is the generated host shape
  # (`request/2`, kept unchanged as the engine implementation).
  defp dispatch(impl, request, opts) do
    cond do
      Code.ensure_loaded?(impl) and function_exported?(impl, :call, 2) ->
        impl.call(request, opts)

      Code.ensure_loaded?(impl) and function_exported?(impl, :request, 2) ->
        wrap_host(impl.request(request, opts))

      true ->
        {:refused, AshAffidavit.Refusal.new(:host_not_started, "#{inspect(impl)} exposes neither call/2 nor request/2")}
    end
  end

  # `AshAffidavit.Host.request/3` answers `{:ok, map}` or `{:error, refusal}`; the outcome
  # comes from the refusal's own closed class table.
  defp wrap_host({:ok, response}) when is_map(response), do: {:ok, response}
  defp wrap_host({:error, refusal}), do: {AshAffidavit.Refusal.outcome(refusal), refusal}

  defp default_impl do
    if Code.ensure_loaded?(AshAffidavit) and function_exported?(AshAffidavit, :call, 2),
      do: AshAffidavit,
      else: nil
  end

  defp env_bytes(opts, env) do
    if Keyword.get(opts, :env, true), do: System.get_env(env), else: nil
  end

  defp supplied({:ok, bytes}) when is_binary(bytes) and bytes != "", do: bytes
  defp supplied(_), do: nil
end
