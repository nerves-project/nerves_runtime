# SPDX-FileCopyrightText: 2023 Frank Hunleth
# SPDX-FileCopyrightText: 2025 Lars Wikman
# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0
defmodule NervesRuntime.FwupOpsTest do
  use ExUnit.Case
  use Mimic

  import ExUnit.CaptureLog

  alias Nerves.Runtime.FwupOps

  setup context do
    ops_fw_path = Path.expand("test/fixture/#{context[:ops_fw] || "ops-status.fw"}")
    devpath = Path.expand("tmp/#{context[:test]}/disk.img")
    _ = File.rm(devpath)
    _ = File.mkdir_p!(Path.dirname(devpath))

    [
      fwup_options: [
        devpath: devpath,
        ops_fw_path: ops_fw_path,
        fwup_path: System.find_executable("fwup"),
        reboot: false
      ]
    ]
  end

  defp read_output(context) do
    File.read!(context.fwup_options[:devpath]) |> String.split("\n") |> List.first()
  end

  describe "revert/1" do
    test "success", context do
      assert :ok = FwupOps.revert(context.fwup_options)
      assert read_output(context) == "revert"
    end

    @tag ops_fw: "ops-fail.fw"
    test "failure", context do
      assert {:error, :fwup_error} = FwupOps.revert(context.fwup_options)
    end
  end

  describe "factory_reset/1" do
    test "success", context do
      assert :ok = FwupOps.factory_reset(context.fwup_options)
      assert read_output(context) == "factory-reset"
    end

    @tag ops_fw: "ops-fail.fw"
    test "failure", context do
      assert {:error, :fwup_error} = FwupOps.factory_reset(context.fwup_options)
    end

    test "returns reboot errors", context do
      Mimic.expect(Nerves.Runtime.Heart, :guarded_immediate_reboot, fn -> {:error, :no_heart} end)
      opts = Keyword.put(context.fwup_options, :reboot, true)
      assert {:error, :no_heart} = FwupOps.factory_reset(opts)
    end
  end

  describe "validate/1" do
    test "success", context do
      assert :ok = FwupOps.validate(context.fwup_options)
      assert read_output(context) == "validate"
    end

    @tag ops_fw: "missing_ops.fw"
    test "missing ops.fw", context do
      assert {:error, :fwup_error} = FwupOps.validate(context.fwup_options)
    end

    test "missing fwup", context do
      fwup_options = Keyword.put(context.fwup_options, :fwup_path, "/does/not/exist/fwup")

      assert {:error, :fwup_not_found} = FwupOps.validate(fwup_options)
    end

    @tag ops_fw: "ops-fail.fw"
    test "failure", context do
      assert capture_log(fn ->
               assert {:error, :fwup_error} = FwupOps.validate(context.fwup_options)
             end) =~ "validate error"
    end
  end

  describe "prevent_revert/1" do
    test "success", context do
      assert :ok = FwupOps.prevent_revert(context.fwup_options)
      assert read_output(context) == "prevent-revert"
    end

    @tag ops_fw: "ops-fail.fw"
    test "failure", context do
      assert {:error, :fwup_error} = FwupOps.prevent_revert(context.fwup_options)
    end
  end

  describe "status/1" do
    defp fwup_status(context, status) do
      opts = Keyword.put(context.fwup_options, :fwup_env, %{"STATUS" => status})
      FwupOps.status(opts)
    end

    test "success", context do
      # ops-status.conf lets you set the status via $STATUS
      assert {:ok, %{active: "a", next: "b"}} = fwup_status(context, "a->b")
      assert {:ok, %{active: "b", next: "a"}} = fwup_status(context, "b->a")
      assert {:ok, %{active: "c", next: "c"}} = fwup_status(context, "c")
      assert {:error, :invalid_status} = fwup_status(context, "xyz")
    end

    test "absolute paths do not depend on the file server", context do
      :sys.suspend(:file_server_2)

      try do
        assert {:ok, %{active: "a", next: "a"}} = fwup_status(context, "a")
      after
        :sys.resume(:file_server_2)
      end
    end

    @tag ops_fw: "ops-fail.fw"
    test "failure", context do
      assert {:error, :fwup_error} = FwupOps.status(context.fwup_options)
    end
  end

  describe "catastrophic failures" do
    test "application stopped", context do
      Application.stop(:nerves_runtime)

      assert {:error, :noproc} = FwupOps.status(context.fwup_options)

      Application.start(:nerves_runtime)
    end

    test "invalid framing and unreported fwup failures", context do
      fwup_path = Path.join(Path.dirname(context.fwup_options[:devpath]), "fake-fwup")
      opts = Keyword.put(context.fwup_options, :fwup_path, fwup_path)
      on_exit(fn -> File.rm!(fwup_path) end)

      log =
        capture_log(fn ->
          for {output, exit_code, expected} <- [
                {"\\000\\000\\000\\010ER", 1, :invalid_framing},
                {"\\000\\000\\000\\002XX", 1, :invalid_framing},
                {"", 1, :fwup_error},
                {"\\000\\000\\000\\010ER", 0, :invalid_framing}
              ] do
            File.write!(fwup_path, "#!/bin/sh\nprintf '#{output}'\nexit #{exit_code}\n")
            File.chmod!(fwup_path, 0o755)
            assert {:error, ^expected} = FwupOps.status(opts)
          end
        end)

      assert log =~ "invalid output"
      assert log =~ "without an error message"
    end
  end

  describe "fwup_timeout" do
    setup context do
      slow_fwup = Path.expand("test/fixture/slow-fwup")
      [fwup_options: Keyword.put(context.fwup_options, :fwup_path, slow_fwup)]
    end

    test "returns an error when fwup takes longer", context do
      put_app_env(:fwup_timeout, 5000)
      opts = Keyword.put(context.fwup_options, :fwup_timeout, 100)

      assert {:error, :timeout} = FwupOps.validate(opts)
    end

    test "succeeds when fwup finishes in time", context do
      put_app_env(:fwup_timeout, 100)
      opts = Keyword.put(context.fwup_options, :fwup_timeout, 5000)
      assert :ok = FwupOps.validate(opts)
      assert read_output(context) == "validate"
    end

    test "uses the application environment", context do
      put_app_env(:fwup_timeout, 5000)

      assert :ok = FwupOps.validate(context.fwup_options)
      assert read_output(context) == "validate"
    end
  end

  describe "fwup_extra_opts" do
    @describetag ops_fw: "ops-execute-unsafe.fw"
    test "execute fails without unsafe", context do
      assert {:error, :fwup_error} = FwupOps.validate(context.fwup_options)
    end

    test "execute succeeds with unsafe", context do
      opts = Keyword.put(context.fwup_options, :fwup_extra_options, ["--unsafe"])
      assert :ok = FwupOps.validate(opts)
      assert read_output(context) == ""
    end
  end

  defp put_app_env(k, v) do
    previous = Application.fetch_env!(:nerves_runtime, k)
    Application.put_env(:nerves_runtime, k, v)
    on_exit(fn -> Application.put_env(:nerves_runtime, k, previous) end)
  end
end
