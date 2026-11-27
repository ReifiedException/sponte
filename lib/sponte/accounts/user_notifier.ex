defmodule Sponte.Accounts.UserNotifier do
  @moduledoc """
  The auth emails, in the recipient's language (task 016) — like
  `Sponte.Notifications.Email`, they speak through `SponteWeb.Gettext`
  so the dictionaries stay single. The recipient's setting decides:
  it is captured from the page locale at registration, so even the
  very first email arrives in the language the person browsed in.
  """

  use Gettext, backend: SponteWeb.Gettext

  import Swoosh.Email

  alias Sponte.Accounts.User
  alias Sponte.Mailer

  # Delivers the email using the application mailer.
  defp deliver(recipient, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from(Application.fetch_env!(:sponte, :mail_from))
      |> subject(subject)
      |> text_body(body)

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  defp in_language(%User{language: language}, fun) do
    Gettext.with_locale(SponteWeb.Gettext, language || "uk", fun)
  end

  defp body(greeting_name, action_line, url) do
    """

    ==============================

    #{gettext("Hi %{email},", email: greeting_name)}

    #{action_line}

    #{url}

    #{gettext("Didn't request this? Just ignore the email.")}

    ==============================
    """
  end

  @doc """
  Deliver instructions to update a user email.
  """
  def deliver_update_email_instructions(user, url) do
    in_language(user, fn ->
      deliver(
        user.email,
        gettext("Sponte: confirm your new email"),
        body(user.email, gettext("Confirm your new address with one click:"), url)
      )
    end)
  end

  @doc """
  Deliver instructions to log in with a magic link.
  """
  def deliver_login_instructions(user, url) do
    case user do
      %User{confirmed_at: nil} -> deliver_confirmation_instructions(user, url)
      _ -> deliver_magic_link_instructions(user, url)
    end
  end

  defp deliver_magic_link_instructions(user, url) do
    in_language(user, fn ->
      deliver(
        user.email,
        gettext("Sponte: your sign-in link"),
        body(user.email, gettext("Log in with one click:"), url)
      )
    end)
  end

  defp deliver_confirmation_instructions(user, url) do
    in_language(user, fn ->
      deliver(
        user.email,
        gettext("Sponte: confirm your account"),
        body(user.email, gettext("Confirm your account with one click:"), url)
      )
    end)
  end
end
