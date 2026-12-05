# SPDX-FileCopyrightText: 2026 Frank Hunleth
#
# SPDX-License-Identifier: Apache-2.0
defmodule Nerves.Runtime.RawFile do
  @moduledoc false

  @doc """
  Read the specified path and bypass the OTP file server

  Replace calls with `File.read!(path, [:raw]) when Elixir 1.20 is required.
  """
  @spec read!(Path.t()) :: binary()
  def read!(path) do
    File.open!(path, [:read, :raw], fn io ->
      case IO.binread(io, :eof) do
        :eof -> ""
        {:error, reason} -> raise File.Error, reason: reason, action: "read file", path: path
        contents -> contents
      end
    end)
  end
end
