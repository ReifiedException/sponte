# Locale is process-local, so these tests can run async.
defmodule SponteWeb.VocabularyTest do
  use ExUnit.Case, async: true

  alias Sponte.Journal.Event
  alias SponteWeb.Vocabulary

  @now ~U[2026-08-11 14:00:00Z]

  defp in_locale(locale, fun) do
    Gettext.put_locale(SponteWeb.Gettext, locale)
    fun.()
  end

  defp ctx(overrides \\ %{}) do
    Map.merge(
      %{
        names: %{},
        titles: %{},
        attachments: %{},
        revised: %{},
        redacted: %{},
        viewer_id: nil,
        now: @now
      },
      overrides
    )
  end

  describe "плюрализация длительности (1/2/5)" do
    test "uk: день / дні / днів" do
      in_locale("uk", fn ->
        assert Vocabulary.duration(0) == "від сьогодні"
        assert Vocabulary.duration(1) == "1 день"
        assert Vocabulary.duration(2) == "2 дні"
        assert Vocabulary.duration(5) == "5 днів"
        assert Vocabulary.duration(11) == "11 днів"
        assert Vocabulary.duration(21) == "21 день"
      end)
    end

    test "ru: день / дня / дней" do
      in_locale("ru", fn ->
        assert Vocabulary.duration(0) == "с сегодня"
        assert Vocabulary.duration(1) == "1 день"
        assert Vocabulary.duration(2) == "2 дня"
        assert Vocabulary.duration(5) == "5 дней"
        assert Vocabulary.duration(11) == "11 дней"
        assert Vocabulary.duration(21) == "21 день"
      end)
    end

    test "en: day / days" do
      in_locale("en", fn ->
        assert Vocabulary.duration(0) == "since today"
        assert Vocabulary.duration(1) == "1 day"
        assert Vocabulary.duration(2) == "2 days"
        assert Vocabulary.duration(5) == "5 days"
      end)
    end
  end

  describe "возраст активности" do
    test "щойно / учора / N днів тому" do
      now = ~U[2026-08-11 14:00:00Z]

      in_locale("uk", fn ->
        assert Vocabulary.age(now, now) == "щойно"
        assert Vocabulary.age(DateTime.add(now, -3, :hour), now) == "3 год тому"
        assert Vocabulary.age(DateTime.add(now, -1, :day), now) == "учора"
        assert Vocabulary.age(DateTime.add(now, -3, :day), now) == "3 дні тому"
      end)

      in_locale("ru", fn ->
        assert Vocabulary.age(DateTime.add(now, -5, :day), now) == "5 дней назад"
      end)

      in_locale("en", fn ->
        assert Vocabulary.age(DateTime.add(now, -2, :day), now) == "2 days ago"
      end)
    end
  end

  describe "картина" do
    test "счётчики и завершение на языке зрителя" do
      now = ~U[2026-08-11 14:00:00Z]

      picture = %{
        state: :moving,
        active_working: 2,
        active_waiting: 1,
        observers: 1,
        last_activity_at: DateTime.add(now, -1, :day),
        waits: []
      }

      in_locale("uk", fn ->
        assert Vocabulary.picture_line(picture, now) == "2 працюють, 1 чекає · активність учора"
        assert Vocabulary.picture_line(%{picture | state: :completed}, now) == "задачу завершено"
      end)

      in_locale("ru", fn ->
        assert Vocabulary.picture_line(picture, now) == "2 работают, 1 ждёт · активность вчера"
      end)

      in_locale("en", fn ->
        assert Vocabulary.picture_line(picture, now) ==
                 "2 working, 1 waiting · activity yesterday"
      end)
    end

    test "нет активных участников" do
      now = ~U[2026-08-11 14:00:00Z]

      picture = %{
        state: :moving,
        active_working: 0,
        active_waiting: 0,
        observers: 1,
        last_activity_at: now,
        waits: []
      }

      in_locale("uk", fn ->
        assert Vocabulary.picture_line(picture, now) ==
                 "активних учасників немає · активність щойно"
      end)
    end
  end

  describe "история задачи" do
    # A representative payload per event type; the map is checked
    # against Event.event_types/0 so a new type cannot slip by silently.
    @payloads %{
      "task_created" => %{"title" => "Задача"},
      "title_changed" => %{"title" => "Нова назва"},
      "description_changed" => %{"description" => "новий опис"},
      "participation_joined" => %{"role" => "active"},
      "participation_left" => %{},
      "role_changed" => %{"from" => "active", "to" => "observer"},
      "invited" => %{"invitation_id" => "i", "invitee_id" => "u"},
      "invite_accepted" => %{"invitation_id" => "i"},
      "invite_declined" => %{"invitation_id" => "i"},
      "invite_redirected" => %{"invitation_id" => "i", "to_user_id" => "u"},
      "waiting" => %{"on" => "external", "description" => "відповіді вендора"},
      "waiting_resolved" => %{},
      "noted_time" => %{"minutes" => 180},
      "time_corrected" => %{"target_event_id" => 1},
      "commented" => %{"text" => "думка"},
      "content_revised" => %{"target_event_id" => 1, "new_text" => "нове"},
      "content_redacted" => %{"target_event_id" => 1, "reason" => "секрет"},
      "scope_extended" => %{"description" => "ще один звіт"},
      "linked" => %{"other_task_id" => "t", "kind" => "hard", "direction" => "needs_other"},
      "unlinked" => %{"other_task_id" => "t"},
      "completed" => %{},
      "reopened" => %{"reason" => "результат неповний"},
      "archived" => %{},
      "estimated" => %{"date" => "2026-08-20"},
      "file_attached" => %{
        "attachment_id" => "f",
        "filename" => "кошторис.pdf",
        "storage_key" => "f"
      },
      "file_removed" => %{"attachment_id" => "f"},
      "circle_entry" => %{
        "role" => "observer",
        "reason" => "потрібна звірка",
        "circle_ids" => ["c"]
      }
    }

    test "все типы дают человеческую строку на трёх языках — о себе и о других" do
      assert map_size(@payloads) == length(Event.event_types())

      for type <- Event.event_types() do
        event = %Event{
          event_id: 7,
          actor_id: "a1",
          type: type,
          payload: Map.fetch!(@payloads, type),
          occurred_at: @now
        }

        # viewer "a1" reads their own row; nil reads somebody else's
        for viewer_id <- ["a1", nil] do
          for locale <- ["uk", "ru"] do
            in_locale(locale, fn ->
              line = Vocabulary.history_line(event, ctx(%{viewer_id: viewer_id}))
              assert is_binary(line) and line != "", "#{locale}/#{type}: пустая строка"
              assert line =~ ~r/\p{Cyrillic}/u, "#{locale}/#{type}: не переведено: #{line}"
              refute line =~ "%{", "#{locale}/#{type}: пустая подстановка: #{line}"

              # uk/ru history speaks in the present tense: no plural
              # past forms ("-ли") about people (decision 005)
              refute line =~ ~r/\p{Cyrillic}+(?:ли|лись|лися)\b/u,
                     "#{locale}/#{type}: похоже на прошедшее время: #{line}"
            end)
          end

          in_locale("en", fn ->
            line = Vocabulary.history_line(event, ctx(%{viewer_id: viewer_id}))
            assert is_binary(line) and line != ""
            refute line == type
            refute line =~ "%{"
          end)
        end
      end
    end

    test "uk/ru — настоящее время, en — прошедшее; о себе — во втором лице" do
      joined = %Event{
        event_id: 1,
        actor_id: "a1",
        type: "participation_joined",
        payload: %{"role" => "active"}
      }

      in_locale("uk", fn ->
        assert Vocabulary.history_line(joined, ctx()) == "входить у задачу"
        assert Vocabulary.history_line(joined, ctx(%{viewer_id: "a1"})) == "входите у задачу"
      end)

      in_locale("ru", fn ->
        assert Vocabulary.history_line(joined, ctx()) == "входит в задачу"
        assert Vocabulary.history_line(joined, ctx(%{viewer_id: "a1"})) == "входите в задачу"
      end)

      in_locale("en", fn ->
        assert Vocabulary.history_line(joined, ctx()) == "stepped in"
        assert Vocabulary.history_line(joined, ctx(%{viewer_id: "a1"})) == "stepped in"
      end)
    end

    test "вход наблюдателем отличается от входа в работу" do
      in_locale("uk", fn ->
        active = %Event{event_id: 1, type: "participation_joined", payload: %{"role" => "active"}}

        observer = %Event{
          event_id: 2,
          type: "participation_joined",
          payload: %{"role" => "observer"}
        }

        refute Vocabulary.history_line(active, ctx()) ==
                 Vocabulary.history_line(observer, ctx())
      end)
    end

    test "revised: последний текст с пометкой, черновик не показывается" do
      comment = %Event{event_id: 1, type: "commented", payload: %{"text" => "чернетка"}}

      in_locale("uk", fn ->
        line = Vocabulary.history_line(comment, ctx(%{revised: %{1 => "чистовик"}}))
        assert line =~ "чистовик"
        assert line =~ "(змінено)"
        refute line =~ "чернетка"
      end)
    end

    test "redacted: содержимое не попадает в строку, видны момент и причина" do
      comment = %Event{event_id: 1, type: "commented", payload: %{"text" => "пароль qwerty"}}

      redaction = %Event{
        event_id: 2,
        type: "content_redacted",
        payload: %{"target_event_id" => 1, "reason" => "секрет у тексті"},
        occurred_at: @now
      }

      in_locale("uk", fn ->
        line = Vocabulary.history_line(comment, ctx(%{redacted: %{1 => redaction}}))
        assert line =~ "приховано"
        assert line =~ "секрет у тексті"
        refute line =~ "qwerty"
        # even a revision of a redacted event must not leak its text
        line =
          Vocabulary.history_line(
            comment,
            ctx(%{redacted: %{1 => redaction}, revised: %{1 => "новий пароль"}})
          )

        refute line =~ "новий пароль"
      end)
    end
  end
end
