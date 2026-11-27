defmodule SponteWeb.UserLive.Registration do
  use SponteWeb, :live_view

  alias Sponte.Accounts
  alias Sponte.Accounts.User
  alias SponteWeb.{ClientIP, SignInThrottle}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm">
        <div class="text-center">
          <.header>
            {gettext("Create an account")}
            <:subtitle>
              {gettext("Already have an account?")}
              <.link navigate={~p"/users/log-in"} class="font-semibold text-brand hover:underline">
                {gettext("Log in")}
              </.link>
            </:subtitle>
          </.header>
        </div>

        <.form for={@form} id="registration_form" phx-submit="save" phx-change="validate">
          <.input
            field={@form[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />

          <.button phx-disable-with={gettext("Creating…")} class="btn btn-primary w-full">
            {gettext("Create an account")}
          </.button>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, %{assigns: %{current_scope: %{user: user}}} = socket)
      when not is_nil(user) do
    {:ok, redirect(socket, to: SponteWeb.UserAuth.signed_in_path(socket))}
  end

  def mount(_params, _session, socket) do
    changeset = Accounts.change_user_email(%User{}, %{}, validate_unique: false)
    # connect_info is readable in mount only; the throttle needs it later.
    socket = assign(socket, :client_ip, ClientIP.from_socket(socket))

    {:ok, assign_form(socket, changeset), temporary_assigns: [form: nil]}
  end

  @impl true
  # The throttle comes before the database (task 034): a throttled
  # registration creates nothing, sends nothing, and answers as a
  # successful one does.
  def handle_event("save", %{"user" => %{"email" => email} = user_params}, socket)
      when is_binary(email) do
    case SignInThrottle.mail(email, socket.assigns.client_ip, :registration) do
      :ok -> register(user_params, socket)
      {:error, :throttled} -> {:noreply, confirmation_sent(socket, email)}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset = Accounts.change_user_email(%User{}, user_params, validate_unique: false)
    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  defp register(user_params, socket) do
    case Accounts.register_user(user_params) do
      {:ok, user} ->
        # The page's locale is the person's first known preference —
        # keep it, so the confirmation email and the first session
        # speak the same language (016).
        {:ok, user} =
          Accounts.update_user_language(user, Gettext.get_locale(SponteWeb.Gettext))

        {:ok, _} =
          Accounts.deliver_login_instructions(
            user,
            &url(~p"/users/log-in/#{&1}")
          )

        {:noreply, confirmation_sent(socket, user.email)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp confirmation_sent(socket, email) do
    socket
    |> put_flash(
      :info,
      gettext(
        "A confirmation email went to %{email} — the link inside finishes the registration.",
        email: email
      )
    )
    |> push_navigate(to: ~p"/users/log-in")
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    form = to_form(changeset, as: "user")
    assign(socket, form: form)
  end
end
