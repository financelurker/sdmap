# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Otp do
  @moduledoc """
  The applications that Erlang/OTP 29 and Elixir 1.20 ship, which the
  connector `otp_release` and the analyzer `beam` leave out where only
  the release's own applications count.
  """

  @apps ~w(asn1 common_test compiler crypto debugger dialyzer diameter edoc
           eex eldap elixir erl_interface erts et eunit ex_unit ftp iex inets
           jinterface kernel logger megaco mix mnesia observer odbc os_mon
           parsetools public_key reltool runtime_tools sasl snmp ssh ssl
           stdlib syntax_tools tftp tools wx xmerl)

  @doc """
  Whether Erlang/OTP or Elixir ship the application of this name.

      iex> SdmapBeamAnalyzer.Otp.app?("crypto")
      true
      iex> SdmapBeamAnalyzer.Otp.app?("greeter")
      false
  """
  @spec app?(String.t()) :: boolean()
  def app?(name), do: name in @apps

  @doc """
  The name of the application in a folder of `lib/` of a release, which
  is `<application>-<version>` or, without a version, the name alone.

      iex> SdmapBeamAnalyzer.Otp.application("sdmap_webmap-0.0.0-dev")
      "sdmap_webmap"
      iex> SdmapBeamAnalyzer.Otp.application("greeter")
      "greeter"
  """
  @spec application(String.t()) :: String.t()
  def application(dir), do: dir |> String.split("-", parts: 2) |> hd()
end
