defmodule SponteWeb.UserSessionController do
  use SponteWeb, :controller

  alias Sponte.Accounts
  alias SponteWeb.{ClientIP, SignInThrottle, UserAuth}

  def create(conn, %{"_action" => "confirmed"} = params) do
    create(conn, params, gettext("Account confirmed — welcome!"))
  end

  def create(conn, params) do
    create(conn, params, gettext("Welcome back!"))
  end

  # magic link login
  defp create(conn, %{"user" => %{"token" => token} = user_params}, info) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, tokens_to_disconnect}} ->
        UserAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> put_flash(:info, info)
        |> UserAuth.log_in_user(user, user_params)

      _ ->
        conn
        |> put_flash(
          :error,
          gettext("This sign-in link has already been used or expired — request a new one.")
        )
        |> redirect(to: ~p"/users/log-in")
    end
  end

  # email + password login. The throttle comes first — before the user
  # lookup and before bcrypt (task 034); a throttled attempt gets exactly
  # the answer of a wrong password.
  defp create(conn, %{"user" => %{"email" => email} = user_params}, info) when is_binary(email) do
    client = ClientIP.from_conn(conn)

    with :ok <- SignInThrottle.password_attempt(email, client),
         {:ok, conn} <- password_sign_in(conn, user_params, info) do
      SignInThrottle.password_succeeded(email, client)
      conn
    else
      {:error, :throttled} -> password_mismatch(conn, email)
      {:error, %Plug.Conn{} = conn} -> conn
    end
  end

  defp password_sign_in(conn, %{"email" => email, "password" => password} = user_params, info) do
    if user = Accounts.get_user_by_email_and_password(email, password) do
      {:ok,
       conn
       |> put_flash(:info, info)
       |> UserAuth.log_in_user(user, user_params)}
    else
      {:error, password_mismatch(conn, email)}
    end
  end

  # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
  defp password_mismatch(conn, email) do
    conn
    |> put_flash(:error, gettext("That email and password don't match."))
    |> put_flash(:email, String.slice(email, 0, 160))
    |> redirect(to: ~p"/users/log-in")
  end

  def update_password(conn, %{"user" => user_params}) do
    user = conn.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)
    {:ok, {_user, expired_tokens}} = Accounts.update_user_password(user, user_params)

    # disconnect all existing LiveViews with old sessions
    UserAuth.disconnect_sessions(expired_tokens)

    # Signed in already, so not throttled: the limits guard only the
    # unauthenticated doors (task 034 §4).
    {_, conn} =
      conn
      |> put_session(:user_return_to, ~p"/users/settings")
      |> password_sign_in(user_params, gettext("Password saved."))

    conn
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, gettext("Signed out."))
    |> UserAuth.log_out_user()
  end
end
