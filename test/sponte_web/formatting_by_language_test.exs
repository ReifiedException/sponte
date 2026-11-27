# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule SponteWeb.FormattingByLanguageTest do
  @moduledoc """
  Task 043: quotes, the short date and the decimal separator follow the
  person's language — on pages the viewer's, in emails the recipient's.
  The accepted formats (§3):

                en        uk       ru
    quotes      “text”    «text»   «text»
    short date  Dec 1     01.12    01.12
    decimal     1.5       1,5      1,5
  """

  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Sponte.AccountsFixtures

  alias Sponte.{Accounts, Coordination, Journal, Notifications}
  alias Sponte.Accounts.Scope
  alias SponteWeb.Vocabulary

  defp in_locale(locale, fun), do: Gettext.with_locale(SponteWeb.Gettext, locale, fun)

  describe "the three functions, by the accepted table" do
    @table %{
      "en" => %{quoted: "“text”", short_date: "Dec 1", decimal: "1.5", size: "1.5 MB"},
      "uk" => %{quoted: "«text»", short_date: "01.12", decimal: "1,5", size: "1,5 МБ"},
      "ru" => %{quoted: "«text»", short_date: "01.12", decimal: "1,5", size: "1,5 МБ"}
    }

    for {locale, expected} <- @table do
      test "#{locale}" do
        expected = unquote(Macro.escape(expected))

        in_locale(unquote(locale), fn ->
          assert Vocabulary.quoted("text") == expected.quoted
          assert Vocabulary.short_date(~D[2026-12-01]) == expected.short_date
          assert Vocabulary.decimal(1.5) == expected.decimal
          assert Vocabulary.file_size(trunc(1.5 * 1024 * 1024)) == expected.size
        end)
      end
    end

    test "a two-digit day and a whole number" do
      in_locale("en", fn ->
        assert Vocabulary.short_date(~D[2026-01-12]) == "Jan 12"
        assert Vocabulary.decimal(25.0) == "25"
        assert Vocabulary.decimal(25) == "25"
      end)

      in_locale("uk", fn ->
        assert Vocabulary.short_date(~D[2026-01-12]) == "12.01"
        assert Vocabulary.decimal(240.46) == "240,5"
      end)
    end
  end

  defp user_in(language) do
    {:ok, user} = Accounts.update_user_language(user_fixture(), language)
    user
  end

  defp create_task!(user, title) do
    {:ok, [created, _]} = Coordination.create_task(Scope.for_user(user), %{title: title})
    created.task_id
  end

  describe "the invitation on the board, in the viewer's language" do
    for {language, context} <- [{"en", "“Need your eyes”"}, {"uk", "«Need your eyes»"}] do
      test language do
        invitee = user_in(unquote(language))
        inviter = user_fixture()
        task_id = create_task!(inviter, "Task")

        {:ok, _} =
          Coordination.invite(
            Scope.for_user(inviter),
            task_id,
            Journal.current_version(task_id),
            invitee.id,
            "Need your eyes"
          )

        {:ok, _view, html} = live(log_in_user(build_conn(), invitee), ~p"/")

        assert html =~ ~s(class="inv-ctx">#{unquote(context)}</p>)
      end
    end
  end

  describe "the estimate on the task page, in the viewer's language" do
    for {language, date} <- [{"en", "Dec 1"}, {"uk", "01.12"}, {"ru", "01.12"}] do
      test language do
        user = user_in(unquote(language))
        task_id = create_task!(user, "Task")
        scope = Scope.for_user(user)
        {:ok, _} = Coordination.step_in(scope, task_id, Journal.current_version(task_id))

        # A December 1st in the future, whatever today is.
        year = Date.utc_today().year + 1

        {:ok, _} =
          Coordination.estimate(
            scope,
            task_id,
            Journal.current_version(task_id),
            Date.new!(year, 12, 1)
          )

        {:ok, view, _html} = live(log_in_user(build_conn(), user), ~p"/tasks/#{task_id}")

        assert has_element?(view, ".p-est", unquote(date))
        assert has_element?(view, "#history li", unquote(date))
      end
    end
  end

  describe "the email, in the recipient's language" do
    defp drain_mailbox do
      receive do
        {:email, _} -> drain_mailbox()
      after
        0 -> :ok
      end
    end

    for {language, title, context} <- [
          {"en", "“Launch”", "“Need your eyes”"},
          {"uk", "«Launch»", "«Need your eyes»"},
          {"ru", "«Launch»", "«Need your eyes»"}
        ] do
      test language do
        inviter = user_in("uk")
        invitee = user_in(unquote(language))
        task_id = create_task!(inviter, "Launch")

        {:ok, _} =
          Coordination.invite(
            Scope.for_user(inviter),
            task_id,
            Journal.current_version(task_id),
            invitee.id,
            "Need your eyes"
          )

        drain_mailbox()
        Notifications.deliver_immediate()

        assert_email_sent(fn email ->
          assert [{_, address}] = email.to
          assert address == invitee.email
          assert email.text_body =~ unquote(title)
          assert email.text_body =~ unquote(context)
        end)
      end
    end
  end
end
