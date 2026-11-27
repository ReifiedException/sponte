# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.UnencodableEmailTest do
  @moduledoc """
  Addresses whose domain Swoosh cannot punycode (task 038, follow-up
  36): refused at the door, and never an exit on the way out. The test
  mailer renders like SMTP (`Sponte.RenderingMailAdapter`), so without
  the guard every send below would exit, not just misbehave.
  """

  use SponteWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Sponte.AccountsFixtures
  import Sponte.DataCase, only: [errors_on: 1]

  alias Sponte.{Accounts, Circles, Coordination, Journal, Mailer, Repo}
  alias Sponte.Accounts.{Scope, User, UserToken}
  alias Sponte.Notifications.{Cursor, Delivery, DigestWorker, ImmediateWorker}

  # The three kinds of domain idna 8 refuses.
  @unencodable [
    empty_label: "someone@team..example.com",
    invalid_punycode: "someone@xn--zz.example.com",
    domain_over_253: "someone@" <> String.duplicate("a.", 127) <> "com"
  ]

  # Stores an address the changeset would refuse — as a row written
  # before this check existed would be.
  defp store_email!(%User{} = user, email) do
    {1, _} = Repo.update_all(from(u in User, where: u.id == ^user.id), set: [email: email])
    %{user | email: email}
  end

  defp drain_mailbox do
    receive do
      {:email, _} -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  defp scope_of(user), do: Scope.for_user(user)
  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user) do
    {:ok, [created, _]} = Coordination.create_task(scope_of(user), %{title: "Задача"})
    created.task_id
  end

  describe "the address check itself" do
    test "matches what idna accepts: plain and internationalised domains pass" do
      assert Mailer.encodable_address?("someone@example.com")
      assert Mailer.encodable_address?("someone@приклад.укр")

      for {_kind, email} <- @unencodable do
        refute Mailer.encodable_address?(email), email
      end
    end
  end

  describe "the changeset refuses the address" do
    for {kind, email} <- @unencodable do
      test "at registration: #{kind}" do
        assert {:error, changeset} =
                 Accounts.register_user(valid_user_attributes(email: unquote(email)))

        assert %{email: [_]} = errors_on(changeset)
        refute Repo.exists?(from(u in User, where: u.email == ^unquote(email)))
      end

      test "at email change: #{kind}" do
        changeset = Accounts.change_user_email(user_fixture(), %{email: unquote(email)})

        refute changeset.valid?
        assert %{email: [_]} = errors_on(changeset)
      end
    end

    test "with the existing dictionary phrase, not a new one" do
      for {_kind, email} <- Keyword.take(@unencodable, [:empty_label, :invalid_punycode]) do
        assert %{email: ["is invalid"]} =
                 errors_on(Accounts.change_user_email(user_fixture(), %{email: email}))
      end

      # The over-253 domain never reaches the check: the length limit
      # (160) refuses it first, one error per field.
      assert %{email: ["should be at most 160 character(s)"]} =
               errors_on(
                 Accounts.change_user_email(user_fixture(), %{
                   email: @unencodable[:domain_over_253]
                 })
               )
    end

    test "control: an internationalised domain is accepted" do
      assert {:ok, _user} =
               Accounts.register_user(valid_user_attributes(email: "someone@приклад.укр"))
    end
  end

  describe "sending to a stored address does not exit" do
    for {kind, email} <- @unencodable do
      test "the mailer refuses and warns: #{kind}" do
        message = Swoosh.Email.new(to: unquote(email), from: "sponte@example.com", subject: "x")

        log =
          capture_log(fn ->
            assert {:error, {:unencodable_address, [unquote(email)]}} = Mailer.deliver(message)
          end)

        assert log =~ "address domain cannot be encoded"
        # Only the domain goes to the log.
        refute log =~ "someone@"
        assert_no_email_sent()
      end

      test "sign-in by link: no exit, no token: #{kind}" do
        user = user_fixture() |> store_email!(unquote(email))
        drain_mailbox()

        capture_log(fn ->
          assert {:error, {:unencodable_address, _}} =
                   Accounts.deliver_login_instructions(user, &"/users/log-in/#{&1}")
        end)

        refute Repo.exists?(
                 from(t in UserToken, where: t.user_id == ^user.id and t.context == "login")
               )

        assert_no_email_sent()
      end
    end

    test "the sign-in page answers as usual instead of crashing", %{conn: conn} do
      user = user_fixture() |> store_email!(@unencodable[:empty_label])
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      capture_log(fn ->
        {:ok, _lv, html} =
          lv
          |> form("#login_form_magic", user: %{email: user.email})
          |> render_submit()
          |> follow_redirect(conn, ~p"/users/log-in")

        assert html =~ "If this address is on the list"
      end)
    end
  end

  describe "Oban jobs finish instead of retrying" do
    for {kind, email} <- @unencodable do
      test "immediate: the batch moves on and later emails still go: #{kind}" do
        inviter = user_fixture()
        stuck = user_fixture() |> store_email!(unquote(email))
        reachable = user_fixture()

        task_id = create_task!(inviter)
        {:ok, _} = Coordination.invite(scope_of(inviter), task_id, v(task_id), stuck.id)
        {:ok, _} = Coordination.invite(scope_of(inviter), task_id, v(task_id), reachable.id)
        drain_mailbox()

        capture_log(fn ->
          assert :ok = Oban.Testing.perform_job(ImmediateWorker, %{}, repo: Repo)
        end)

        assert_email_sent(fn email -> Enum.map(email.to, &elem(&1, 1)) == [reachable.email] end)
        last = Journal.events_after(0, 1000) |> List.last()
        assert Cursor.get("notifications") == last.event_id

        # Handled for good: the next run neither retries nor warns again.
        drain_mailbox()

        log =
          capture_log(fn ->
            assert :ok = Oban.Testing.perform_job(ImmediateWorker, %{}, repo: Repo)
          end)

        refute log =~ "cannot be encoded"
        assert_no_email_sent()
      end

      test "circle invitation: recorded as handled, not retried every minute: #{kind}" do
        holder = user_fixture()
        stuck = user_fixture() |> store_email!(unquote(email))
        {:ok, event} = Circles.create_circle(scope_of(holder), %{name: "Коло"})
        version = Circles.Journal.current_version(event.circle_id)
        {:ok, invited} = Circles.invite(scope_of(holder), event.circle_id, version, stuck.id)
        drain_mailbox()

        capture_log(fn ->
          assert :ok = Oban.Testing.perform_job(ImmediateWorker, %{}, repo: Repo)
        end)

        assert Delivery.sent?("circle_invitation", invited.payload["invitation_id"])

        log =
          capture_log(fn ->
            assert :ok = Oban.Testing.perform_job(ImmediateWorker, %{}, repo: Repo)
          end)

        refute log =~ "cannot be encoded"
        assert_no_email_sent()
      end

      test "digest: the job succeeds and other observers still get theirs: #{kind}" do
        worker = user_fixture()

        observers =
          for email <- [unquote(email), nil] do
            observer = user_fixture()
            observer = if email, do: store_email!(observer, email), else: observer
            task_id = create_task!(observer)
            {:ok, _} = Coordination.step_in(scope_of(worker), task_id, v(task_id))
            {:ok, _} = Coordination.comment(scope_of(worker), task_id, v(task_id), "новина")
            observer
          end

        [_stuck, reachable] = observers
        drain_mailbox()

        capture_log(fn ->
          assert :ok = Oban.Testing.perform_job(DigestWorker, %{}, repo: Repo)
        end)

        assert_email_sent(fn email -> Enum.map(email.to, &elem(&1, 1)) == [reachable.email] end)
        assert_no_email_sent()
      end
    end
  end
end
