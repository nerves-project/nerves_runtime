# SPDX-FileCopyrightText: 2017 Justin Schneck
# SPDX-FileCopyrightText: 2018 Frank Hunleth
# SPDX-FileCopyrightText: 2022 Jon Carstens
#
# SPDX-License-Identifier: Apache-2.0
defmodule Nerves.Runtime.KVTest do
  use ExUnit.Case, async: false
  use Mimic
  doctest Nerves.Runtime.KV

  alias Nerves.Runtime.FwupOps
  alias Nerves.Runtime.KV

  defmodule FailingBackend do
    @behaviour Nerves.Runtime.KVBackend

    @impl true
    def load(_options), do: {:ok, %{}}

    @impl true
    def save(_contents, options), do: {:error, Keyword.fetch!(options, :reason)}
  end

  @moduletag capture_log: true

  @kv %{
    "a.nerves_fw_application_part0_devpath" => "/dev/mmcblk0p3",
    "a.nerves_fw_application_part0_fstype" => "ext4",
    "a.nerves_fw_application_part0_target" => "/root",
    "a.nerves_fw_architecture" => "arm",
    "a.nerves_fw_author" => "The Nerves Team",
    "a.nerves_fw_description" => "",
    "a.nerves_fw_misc" => "",
    "a.nerves_fw_platform" => "rpi0",
    "a.nerves_fw_product" => "test_app",
    "a.nerves_fw_uuid" => "d9492bdb-94de-5288-425e-2de6928ef99c",
    "a.nerves_fw_vcs_identifier" => "",
    "a.nerves_fw_version" => "0.1.0",
    "b.nerves_fw_application_part0_devpath" => "/dev/mmcblk0p3",
    "b.nerves_fw_application_part0_fstype" => "ext4",
    "b.nerves_fw_application_part0_target" => "/root",
    "b.nerves_fw_architecture" => "arm",
    "b.nerves_fw_author" => "The Nerves Team",
    "b.nerves_fw_description" => "",
    "b.nerves_fw_misc" => "",
    "b.nerves_fw_platform" => "rpi0",
    "b.nerves_fw_product" => "test_app",
    "b.nerves_fw_uuid" => "4e08ad59-fa3c-5498-4a58-179b43cc1a25",
    "b.nerves_fw_vcs_identifier" => "",
    "b.nerves_fw_version" => "0.1.1",
    "nerves_fw_active" => "b",
    "nerves_fw_devpath" => "/dev/mmcblk0",
    "nerves_serial_number" => "123456"
  }

  setup_all do
    Application.stop(:nerves_runtime)

    on_exit(fn ->
      Application.start(:nerves_runtime)
    end)
  end

  setup context do
    options =
      context[:kv_options] || [kv_backend: {Nerves.Runtime.KVBackend.InMemory, contents: @kv}]

    if !context[:dont_start] do
      start_supervised!({KV, options})
    end

    :ok
  end

  test "can get single value from kv" do
    assert KV.get("nerves_fw_active") == "b"
  end

  test "can get all values from kv" do
    assert KV.get_all() == @kv
  end

  test "can get all active values from kv" do
    active = Map.fetch!(@kv, "nerves_fw_active")

    active_values =
      @kv
      |> Enum.filter(&String.starts_with?(elem(&1, 0), active))
      |> Enum.map(&{String.trim_leading(elem(&1, 0), active <> "."), elem(&1, 1)})
      |> Enum.into(%{})

    assert KV.get_all_active() == active_values
  end

  test "can get single active value from kv" do
    active_value = Map.get(@kv, "b.nerves_fw_version")
    assert KV.get_active("nerves_fw_version") == active_value
  end

  test "put/2" do
    assert :ok = KV.put("test_key", "test_value")
    assert KV.get("test_key") == "test_value"
  end

  test "put/1" do
    assert :ok = KV.put(%{"test_key1" => "test_value1", "test_key2" => "test_value2"})
    assert KV.get("test_key1") == "test_value1"
    assert KV.get("test_key2") == "test_value2"
  end

  test "put_active/2" do
    assert :ok = KV.put_active("active_test_key", "active_test_value")
    assert KV.get_active("active_test_key") == "active_test_value"
  end

  test "put_active/1" do
    assert :ok =
             KV.put_active(%{
               "active_test_key1" => "active_test_value1",
               "active_test_key2" => "active_test_value2"
             })

    assert KV.get_active("active_test_key1") == "active_test_value1"
    assert KV.get_active("active_test_key2") == "active_test_value2"
  end

  @tag kv_options: [kv_backend: {FailingBackend, reason: :write_failed}]
  test "propagates atom backend errors" do
    assert {:error, :write_failed} = KV.put("key", "value")
    assert {:error, :write_failed} = KV.put_active("key", "value")
  end

  @tag kv_options: [kv_backend: {FailingBackend, reason: "write failed"}]
  test "rejects non-atom backend errors" do
    assert inspect(catch_exit(KV.put("key", "value"))) =~ "Invalid KV backend save result"
  end

  test "reload/1" do
    # Check the basics and set the serial number to something else
    assert KV.get("nerves_serial_number") == "123456"
    KV.put("nerves_serial_number", "654321")
    assert KV.get("nerves_serial_number") == "654321"

    KV.reload()

    # Check that the serial number is back to the original value
    assert KV.get("nerves_serial_number") == "123456"
  end

  @tag kv_options: [{:modules, [{Nerves.Runtime.KV.Mock, %{"key" => "value"}}]}]
  test "old modules configuration" do
    assert KV.get("key") == "value"

    assert :ok = KV.put("test_key", "test_value")
    assert KV.get("test_key") == "test_value"
  end

  @tag kv_options: [{Nerves.Runtime.KV.Mock, %{"key" => "value"}}]
  test "old configuration" do
    assert KV.get("key") == "value"

    assert :ok = KV.put("test_key", "test_value")
    assert KV.get("test_key") == "test_value"
  end

  @tag kv_options: [kv_backend: Nerves.Runtime.KVBackend.InMemory]
  test "empty configuration" do
    assert KV.get_all() == %{}
  end

  @tag kv_options: [kv_backend: Nerves.Runtime.KVBackend.BadBad]
  test "bad configuration reverts to empty" do
    assert KV.get_all() == %{}
  end

  describe "active slot timeout" do
    setup do
      allow(FwupOps, self(), Process.whereis(KV))
      :ok
    end

    test "returns empty values before the first successful refresh and retries" do
      expect(FwupOps, :status, 4, fn _opts -> {:error, :timeout} end)
      expect(FwupOps, :status, fn _opts -> {:ok, %{active: "a", next: "a"}} end)

      assert KV.get("nerves_serial_number") == nil
      assert KV.get_active("nerves_fw_version") == nil
      assert KV.get_all() == %{}
      assert KV.get_all_active() == %{}

      assert KV.get_all() == @kv
      assert KV.get_active("nerves_fw_version") == "0.1.0"
    end

    test "preserves cached contents and active slot until a refresh succeeds" do
      expect(FwupOps, :status, fn _opts -> {:ok, %{active: "b", next: "b"}} end)
      expect(FwupOps, :status, 4, fn _opts -> {:error, :timeout} end)
      expect(FwupOps, :status, fn _opts -> {:ok, %{active: "a", next: "a"}} end)

      assert :ok = KV.put("nerves_serial_number", "cached")
      cached = KV.get_all()
      cached_active = KV.get_all_active()
      assert :ok = KV.reload()

      assert KV.get("nerves_serial_number") == "cached"
      assert KV.get_active("nerves_fw_version") == "0.1.1"
      assert KV.get_all() == cached
      assert KV.get_all_active() == cached_active

      assert KV.get_active("nerves_fw_version") == "0.1.0"
      assert KV.get("nerves_serial_number") == "123456"
    end

    @tag kv_options: [kv_backend: {FailingBackend, reason: :write_failed}]
    test "rejects writes on timeout and retains the backend for retries" do
      expect(FwupOps, :status, 2, fn _opts -> {:error, :timeout} end)
      expect(FwupOps, :status, fn _opts -> {:ok, %{active: "a", next: "a"}} end)

      assert {:error, :timeout} = KV.put("key", "value")
      assert {:error, :timeout} = KV.put_active("key", "value")

      assert {:error, :write_failed} = KV.put("key", "value")
      assert KV.get_all() == %{}
    end
  end

  describe "active slot from fwup" do
    # The ops.fw status task reports "a"; the KV contents say "b". fwup takes
    # 1.5 s, longer than FwupOps' 1 s default.
    setup do
      devpath = Path.expand("tmp/kv_fwup/disk.img")
      File.mkdir_p!(Path.dirname(devpath))

      start_supervised!(
        {Nerves.Runtime.FwupOps,
         devpath: devpath,
         fwup_path: Path.expand("test/fixture/slow-fwup"),
         fwup_env: %{"STATUS" => "a", "SLOW_FWUP_DELAY" => "1.5"},
         ops_fw_path: Path.expand("test/fixture/ops-status.fw")}
      )

      :ok
    end

    @tag kv_options: [
           kv_backend: {Nerves.Runtime.KVBackend.InMemory, contents: @kv},
           fwup_timeout: 5000
         ]
    test "uses the configured fwup timeout" do
      assert KV.get_active("nerves_fw_version") == "0.1.0"
    end
  end

  @tag dont_start: true
  test "application stopped" do
    assert KV.get("nerves_serial_number") == nil
    assert KV.get_active("nerves_fw_version") == nil
    assert KV.get_all() == %{}
    assert KV.get_all_active() == %{}

    assert KV.reload() == :ok

    assert {:error, :nerves_runtime_not_running} = KV.put("test_key", "test_value")
    assert {:error, :nerves_runtime_not_running} = KV.put_active("test_key", "test_value")
  end
end
