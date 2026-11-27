# async: false — installs the global test clock (Sponte.ThrottleClock).
defmodule Sponte.ThrottleTest do
  use ExUnit.Case, async: false

  alias Sponte.{Throttle, ThrottleClock}

  @defaults [
    password_email: {5, 15},
    password_client: {20, 15},
    mail_email: {3, 15},
    mail_client: {30, 60}
  ]

  setup do
    ThrottleClock.install()
    %{key: "key-#{System.unique_integer([:positive])}"}
  end

  defp hits(limit, key, n), do: for(_ <- 1..n, do: Throttle.hit(limit, key))

  describe "counting" do
    test "the limit-th event passes; the next is the first throttled, then again", %{key: key} do
      assert hits(:mail_email, key, 3) == [:ok, :ok, :ok]
      assert Throttle.hit(:mail_email, key) == {:error, {:throttled, :first}}
      assert hits(:mail_email, key, 3) == List.duplicate({:error, {:throttled, :again}}, 3)
    end

    test "keys and limits count independently", %{key: key} do
      hits(:mail_email, key, 4)

      assert Throttle.hit(:mail_email, key <> "-other") == :ok
      assert Throttle.hit(:password_email, key) == :ok
    end

    test "when the window ends, events pass again", %{key: key} do
      hits(:mail_email, key, 4)
      assert Throttle.hit(:mail_email, key) == {:error, {:throttled, :again}}

      ThrottleClock.advance(:timer.minutes(15))
      assert hits(:mail_email, key, 3) == [:ok, :ok, :ok]
      # A new window has its own first crossing.
      assert Throttle.hit(:mail_email, key) == {:error, {:throttled, :first}}
    end

    test "concurrent hits are counted exactly: update_counter, no lost updates", %{key: key} do
      results =
        1..200
        |> Task.async_stream(fn _ -> Throttle.hit(:mail_client, key) end, max_concurrency: 50)
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &(&1 == :ok)) == 30
      # Exactly one caller saw the crossing, however the 50 raced.
      assert Enum.count(results, &(&1 == {:error, {:throttled, :first}})) == 1
      assert Enum.count(results, &(&1 == {:error, {:throttled, :again}})) == 169
    end

    test "refund takes one event back and never goes below zero", %{key: key} do
      Throttle.refund(:password_client, key)
      assert hits(:password_client, key, 20) == List.duplicate(:ok, 20)

      Throttle.refund(:password_client, key)
      assert Throttle.hit(:password_client, key) == :ok
      assert Throttle.hit(:password_client, key) == {:error, {:throttled, :first}}
    end

    test "reset clears the current window", %{key: key} do
      hits(:password_email, key, 6)
      Throttle.reset(:password_email, key)
      assert Throttle.hit(:password_email, key) == :ok
    end
  end

  describe "memory" do
    test "sweep deletes the rows of ended windows, and only those", %{key: key} do
      before = Throttle.size()

      for i <- 1..100, do: Throttle.hit(:mail_email, "#{key}-#{i}")
      for i <- 1..100, do: Throttle.hit(:mail_client, "#{key}-#{i}")
      assert Throttle.size() == before + 200

      # mail_email windows (15 min) are over; mail_client (60 min) are not.
      ThrottleClock.advance(:timer.minutes(15))
      assert Throttle.sweep() >= 100
      assert Throttle.size() <= before + 100

      ThrottleClock.advance(:timer.minutes(45))
      Throttle.sweep()
      assert Throttle.size() <= before
    end

    test "the owning process sweeps on its own timer", %{key: key} do
      Throttle.hit(:mail_email, key)
      ThrottleClock.advance(:timer.minutes(15))

      pid = Process.whereis(Throttle)
      send(pid, :sweep)
      # A synchronous call after the message: the sweep has run.
      :sys.get_state(pid)

      assert :ets.match(Throttle, {{:mail_email, key, :_}, :_, :_}) == []
    end
  end

  describe "configuration" do
    test "without variables the defaults from config/config.exs hold" do
      assert Application.fetch_env!(:sponte, Throttle) |> Enum.sort() == Enum.sort(@defaults)
      assert Throttle.runtime_limits(fn _ -> nil end) == []
    end

    test "a valid variable overrides its limit only" do
      env = %{"THROTTLE_MAIL_EMAIL" => "7/30", "THROTTLE_PASSWORD_CLIENT" => " 50/5 "}

      assert Throttle.runtime_limits(&env[&1]) |> Enum.sort() ==
               [mail_email: {7, 30}, password_client: {50, 5}]
    end

    test "a malformed value refuses to start, naming the variable" do
      for bad <- [
            "",
            "0",
            "0/15",
            "5/0",
            "5",
            "/15",
            "5/",
            "-1/15",
            "5/15/1",
            "five/15",
            "5.5/15"
          ] do
        error =
          assert_raise ArgumentError, fn ->
            Throttle.runtime_limits(&if(&1 == "THROTTLE_MAIL_CLIENT", do: bad))
          end

        assert error.message =~ "THROTTLE_MAIL_CLIENT must be COUNT/MINUTES"
        assert error.message =~ inspect(bad)
      end
    end

    test "config/runtime.exs reads the variables" do
      on_exit(fn -> System.delete_env("THROTTLE_MAIL_EMAIL") end)

      System.put_env("THROTTLE_MAIL_EMAIL", "9/45")
      config = Config.Reader.read!("config/runtime.exs", env: :test, target: :host)
      assert config[:sponte][Throttle][:mail_email] == {9, 45}

      System.put_env("THROTTLE_MAIL_EMAIL", "0/45")

      assert_raise ArgumentError, ~r/THROTTLE_MAIL_EMAIL/, fn ->
        Config.Reader.read!("config/runtime.exs", env: :test, target: :host)
      end
    end
  end
end
