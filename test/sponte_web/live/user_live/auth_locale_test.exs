# async: false — shares the journal-free auth tables, but keeps the
# suite's convention for web tests.
defmodule SponteWeb.AuthLocaleTest do
  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Sponte.AccountsFixtures

  alias Sponte.Accounts
  alias Sponte.Accounts.User

  # Before authentication the browser's Accept-Language decides (016).
  defp browse(conn, header), do: put_req_header(conn, "accept-language", header)

  # The auth fixtures deliver emails of their own.
  defp drain_mailbox do
    receive do
      {:email, _} -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  test "страницы до входа говорят на языке браузера; незнакомый язык — en", %{conn: conn} do
    {:ok, _lv, html} = live(browse(conn, "uk-UA,uk;q=0.9,en;q=0.5"), ~p"/users/log-in")
    assert html =~ "Надіслати посилання для входу"
    refute html =~ "Email me a sign-in link"
    refute html =~ "Register for an account"

    {:ok, _lv, html} = live(browse(conn, "ru-RU,ru;q=0.9"), ~p"/users/register")
    assert html =~ "Создать аккаунт"
    refute html =~ "Create an account"

    {:ok, _lv, html} = live(browse(conn, "de-DE,de;q=0.9"), ~p"/users/log-in")
    assert html =~ "Email me a sign-in link"
  end

  test "регистрация на ru: флэш, письмо и первая настройка языка — ru", %{conn: conn} do
    conn = browse(conn, "ru-RU,ru;q=0.9")
    {:ok, lv, _html} = live(conn, ~p"/users/register")

    result =
      form(lv, "#registration_form", user: %{email: "novachok@example.com"})
      |> render_submit()

    {:ok, _lv, html} = follow_redirect(result, conn)
    assert html =~ "Письмо с подтверждением ушло на"

    assert_email_sent(fn email ->
      assert email.subject == "Sponte: подтвердите аккаунт"
      assert email.text_body =~ "Подтвердите аккаунт одним кликом:"
    end)

    # the page's locale became the person's first language setting
    assert Accounts.get_user_by_email("novachok@example.com").language == "ru"
  end

  test "рождение аккаунта: uk из списка предпочтений; незнакомый язык — en (018)", %{conn: conn} do
    conn_uk = browse(conn, "uk-UA,ru;q=0.8")
    {:ok, lv, _html} = live(conn_uk, ~p"/users/register")
    form(lv, "#registration_form", user: %{email: "ukrainskyi@example.com"}) |> render_submit()
    assert Accounts.get_user_by_email("ukrainskyi@example.com").language == "uk"

    conn_de = browse(conn, "de-DE,de;q=0.9")
    {:ok, lv, _html} = live(conn_de, ~p"/users/register")
    form(lv, "#registration_form", user: %{email: "deutsch@example.com"}) |> render_submit()
    assert Accounts.get_user_by_email("deutsch@example.com").language == "en"
  end

  test "существующий пользователь при входе сохраняет свой выбор независимо от браузера", %{
    conn: conn
  } do
    user = user_fixture()
    {:ok, user} = Accounts.update_user_language(user, "ru")

    conn = conn |> browse("uk-UA,uk;q=0.9") |> log_in_user(user)
    {:ok, _lv, html} = live(conn, ~p"/")

    assert html =~ "Моя доска"
    refute html =~ "Моя дошка"
    assert Accounts.get_user!(user.id).language == "ru"
  end

  test "корневая шапка говорит словарём: аноним по браузеру, вошедший по настройке", %{
    conn: conn
  } do
    # the root layout renders only on the dead render — fetch raw HTML
    html = conn |> browse("uk-UA,uk;q=0.9") |> get(~p"/users/log-in") |> html_response(200)
    assert html =~ ~s(lang="uk")
    assert html =~ "Створити акаунт"
    refute html =~ ">Register<"

    user = user_fixture()
    {:ok, user} = Accounts.update_user_language(user, "ru")
    html = conn |> log_in_user(user) |> get(~p"/users/settings") |> html_response(200)
    assert html =~ ~s(lang="ru")
    assert html =~ "Настройки"
    assert html =~ "Выйти"
    refute html =~ ">Log out<"
  end

  test "magic-link письмо уходит на языке настройки получателя" do
    # confirmed — otherwise the confirmation email goes out instead
    user = user_fixture() |> User.confirm_changeset() |> Sponte.Repo.update!()
    {:ok, user} = Accounts.update_user_language(user, "uk")
    drain_mailbox()

    {:ok, _} = Accounts.deliver_login_instructions(user, fn token -> "http://x/#{token}" end)

    assert_email_sent(fn email ->
      assert email.subject == "Sponte: посилання для входу"
      assert email.text_body =~ "Увійти одним кліком:"
    end)
  end
end
