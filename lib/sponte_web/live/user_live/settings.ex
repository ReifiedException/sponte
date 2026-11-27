defmodule SponteWeb.UserLive.Settings do
  use SponteWeb, :live_view

  # Explicit refusal even if the live_session hooks are skipped
  # (EEF-CVE-2026-126334 workaround, task 036). It must come before
  # sudo mode, which assumes a user is present.
  on_mount {SponteWeb.UserAuth, :require_authenticated}
  on_mount {SponteWeb.UserAuth, :require_sudo_mode}

  alias Sponte.Accounts
  alias Sponte.Accounts.Scope

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="text-center">
        <.header>
          {gettext("Your settings")}
          <:subtitle>{gettext("Your name, email and password")}</:subtitle>
        </.header>
      </div>

      <.form for={@name_form} id="name_form" phx-submit="update_name">
        <.input
          field={@name_form[:name]}
          type="text"
          label={gettext("Name")}
          autocomplete="name"
          placeholder={gettext("How your name appears on boards and invitations")}
        />
        <.button variant="primary" phx-disable-with={gettext("Saving…")}>{gettext("Save")}</.button>
      </.form>

      <div class="divider" />

      <.form for={@language_form} id="language_form" phx-submit="update_language">
        <.input
          field={@language_form[:language]}
          type="select"
          label={gettext("Language")}
          options={[{"Українська", "uk"}, {"English", "en"}, {"Русский", "ru"}]}
        />
        <.button variant="primary" phx-disable-with={gettext("Saving…")}>{gettext("Save")}</.button>
      </.form>

      <div class="divider" />

      <.form for={@email_form} id="email_form" phx-submit="update_email" phx-change="validate_email">
        <.input
          field={@email_form[:email]}
          type="email"
          label="Email"
          autocomplete="username"
          spellcheck="false"
          required
        />
        <.button variant="primary" phx-disable-with={gettext("Changing…")}>
          {gettext("Change email")}
        </.button>
      </.form>

      <div class="divider" />

      <.form
        for={@password_form}
        id="password_form"
        action={~p"/users/update-password"}
        method="post"
        phx-change="validate_password"
        phx-submit="update_password"
        phx-trigger-action={@trigger_submit}
      >
        <input
          name={@password_form[:email].name}
          type="hidden"
          id="hidden_user_email"
          spellcheck="false"
          value={@current_email}
        />
        <.input
          field={@password_form[:password]}
          type="password"
          label={gettext("New password")}
          autocomplete="new-password"
          spellcheck="false"
          required
        />
        <.input
          field={@password_form[:password_confirmation]}
          type="password"
          label={gettext("Confirm new password")}
          autocomplete="new-password"
          spellcheck="false"
        />
        <.button variant="primary" phx-disable-with={gettext("Saving…")}>
          {gettext("Save")}
        </.button>
      </.form>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, gettext("Email changed."))

        {:error, _} ->
          put_flash(
            socket,
            :error,
            gettext("This confirmation link has already been used or expired.")
          )
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, user.email)
      |> assign(:name_form, to_form(Accounts.change_user_name(user)))
      |> assign(:language_form, to_form(Accounts.change_user_language(user)))
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)

    {:ok, socket}
  end

  @impl true
  def handle_event("update_name", %{"user" => user_params}, socket) do
    user = socket.assigns.current_scope.user

    case Accounts.update_user_name(user, user_params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(:current_scope, Scope.for_user(user))
         |> assign(:name_form, to_form(Accounts.change_user_name(user)))
         |> put_flash(:info, gettext("Name saved."))}

      {:error, changeset} ->
        {:noreply, assign(socket, :name_form, to_form(changeset, action: :insert))}
    end
  end

  def handle_event("update_language", %{"user" => %{"language" => language}}, socket) do
    case Accounts.update_user_language(socket.assigns.current_scope.user, language) do
      {:ok, _user} ->
        # Re-mount so the Locale hook re-reads the setting and the whole
        # page — the visible feedback — re-renders in the new language.
        {:noreply, push_navigate(socket, to: ~p"/users/settings")}

      {:error, changeset} ->
        {:noreply, assign(socket, :language_form, to_form(changeset, action: :insert))}
    end
  end

  @impl true
  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params

    email_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_email(user, user_params) do
      %{valid?: true} = changeset ->
        Accounts.deliver_user_update_email_instructions(
          Ecto.Changeset.apply_action!(changeset, :insert),
          user.email,
          &url(~p"/users/settings/confirm-email/#{&1}")
        )

        info = gettext("A confirmation link went to the new address.")
        {:noreply, socket |> put_flash(:info, info)}

      changeset ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params

    password_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end
end
