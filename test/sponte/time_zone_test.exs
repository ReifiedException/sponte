# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.TimeZoneTest do
  @moduledoc "Task 040: calendar dates in the viewer's zone; shared rules on UTC."

  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Board, Coordination, Journal, TimeZone}
  alias Sponte.Journal.TaskProjection
  alias SponteWeb.Vocabulary

  defp at(date, time, zone), do: DateTime.new!(date, time, zone, Tz.TimeZoneDatabase)

  defp en(fun), do: Gettext.with_locale(SponteWeb.Gettext, "en", fun)

  describe "the date line follows the zone of now" do
    # One moment: 2026-11-21 23:30 UTC.
    test "01:30 in Kyiv is already the local Sunday, not the UTC Saturday" do
      kyiv = at(~D[2026-11-22], ~T[01:30:00], "Europe/Kyiv")
      assert DateTime.to_date(DateTime.shift_zone!(kyiv, "Etc/UTC")) == ~D[2026-11-21]

      en(fn -> assert Vocabulary.date_line(kyiv) == "Sunday, November 22" end)
    end

    test "the same moment in Los Angeles is its own Saturday afternoon" do
      la =
        at(~D[2026-11-22], ~T[01:30:00], "Europe/Kyiv")
        |> DateTime.shift_zone!("America/Los_Angeles", Tz.TimeZoneDatabase)

      assert DateTime.to_date(la) == ~D[2026-11-21]
      en(fn -> assert Vocabulary.date_line(la) == "Saturday, November 21" end)
    end

    test "\"yesterday\" is the viewer's yesterday" do
      # 22:00 UTC on the 20th is already the 21st in Kyiv.
      event = ~U[2026-11-20 22:00:00Z]
      kyiv_morning = at(~D[2026-11-22], ~T[09:00:00], "Europe/Kyiv")
      utc_morning = DateTime.shift_zone!(kyiv_morning, "Etc/UTC")

      en(fn ->
        assert Vocabulary.age(event, kyiv_morning) == "yesterday"
        assert Vocabulary.age(event, utc_morning) == "2 days ago"
      end)
    end
  end

  describe "the cooling thresholds stay on UTC dates" do
    test "a viewer far east sees the same state as everyone" do
      owner = user_fixture()

      {:ok, [created, _]} =
        Coordination.create_task(Scope.for_user(owner), %{title: "Задача"})

      task_id = created.task_id

      # By UTC: 5 calendar days → cooling. In Kiritimati (UTC+14) the
      # same pair of moments is 4 days apart, which would read "moving".
      activity = ~U[2026-11-15 11:00:00Z]
      now_utc = ~U[2026-11-20 09:00:00Z]

      Repo.update_all(from(t in TaskProjection, where: t.task_id == ^task_id),
        set: [last_activity_at: activity]
      )

      now_far_east = DateTime.shift_zone!(now_utc, "Pacific/Kiritimati", Tz.TimeZoneDatabase)
      assert TimeZone.calendar_days(activity, now_far_east) == 4

      assert Board.picture(Scope.for_user(owner), task_id, now_utc).state == :cooling
      assert Board.picture(Scope.for_user(owner), task_id, now_far_east).state == :cooling
    end
  end

  describe "the estimate bound in the command layer" do
    setup do
      owner = user_fixture()
      worker = user_fixture()
      {:ok, [created, _]} = Coordination.create_task(Scope.for_user(owner), %{title: "Задача"})
      {:ok, _} = Coordination.step_in(Scope.for_user(worker), created.task_id, 2)
      %{worker: worker, task_id: created.task_id}
    end

    defp estimate(worker, task_id, date) do
      Coordination.estimate(
        Scope.for_user(worker),
        task_id,
        Journal.current_version(task_id),
        date
      )
    end

    test "yesterday by UTC is accepted — someone's today", %{worker: w, task_id: t} do
      # In the evening in Los Angeles UTC is already on the next day: the
      # person's today is UTC's yesterday.
      assert {:ok, _} = estimate(w, t, Date.add(Date.utc_today(), -1))
    end

    test "the day before yesterday by UTC is today nowhere: refused", %{worker: w, task_id: t} do
      assert {:error, :estimate_in_past} = estimate(w, t, Date.add(Date.utc_today(), -2))
    end
  end

  describe "the instance zone setting" do
    test "the default is Etc/UTC" do
      assert TimeZone.instance() == "Etc/UTC"
      assert TimeZone.runtime_config(fn _ -> nil end) == []
    end

    test "a known IANA name is taken" do
      assert TimeZone.runtime_config(&if(&1 == "INSTANCE_TIME_ZONE", do: " Europe/Kyiv ")) ==
               [instance_time_zone: "Europe/Kyiv"]
    end

    test "anything else refuses to start, naming the variable" do
      for bad <- ["", " ", "Kyiv", "Europe/Kiev2", "+02:00", "UTC+2", "Mars/Olympus"] do
        error =
          assert_raise ArgumentError, fn ->
            TimeZone.runtime_config(&if(&1 == "INSTANCE_TIME_ZONE", do: bad))
          end

        assert error.message =~ "INSTANCE_TIME_ZONE must be an IANA time zone name"
        assert error.message =~ inspect(bad)
      end
    end

    test "config/runtime.exs reads the variable" do
      on_exit(fn -> System.delete_env("INSTANCE_TIME_ZONE") end)

      System.put_env("INSTANCE_TIME_ZONE", "America/Los_Angeles")
      config = Config.Reader.read!("config/runtime.exs", env: :test, target: :host)
      assert config[:sponte][:instance_time_zone] == "America/Los_Angeles"

      System.put_env("INSTANCE_TIME_ZONE", "Nowhere/Land")

      assert_raise ArgumentError, ~r/INSTANCE_TIME_ZONE/, fn ->
        Config.Reader.read!("config/runtime.exs", env: :test, target: :host)
      end
    end

    test "the digest cron runs in the instance zone" do
      {Oban.Plugins.Cron, opts} =
        Sponte.Application.oban_config()
        |> Keyword.fetch!(:plugins)
        |> List.keyfind(Oban.Plugins.Cron, 0)

      assert opts[:timezone] == TimeZone.instance()
    end
  end
end
