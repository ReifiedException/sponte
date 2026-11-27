defmodule Sponte.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true
    field :name, :string
    field :language, :string, default: "uk"

    timestamps(type: :utc_datetime)
  end

  @languages ~w(uk en ru)

  def languages, do: @languages

  @doc "A user changeset for changing the display name."
  def name_changeset(user, attrs) do
    user
    |> cast(attrs, [:name])
    |> validate_length(:name, max: 160)
  end

  @doc "A user changeset for changing the interface language."
  def language_changeset(user, attrs) do
    user
    |> cast(attrs, [:language])
    |> validate_required([:language])
    |> validate_inclusion(:language, @languages)
  end

  @doc """
  A user changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
  """
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      |> validate_length(:email, max: 160)
      |> validate_encodable_domain()
      |> validate_allowed_email()

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:email, Sponte.Repo)
      |> unique_constraint(:email)
      |> validate_email_changed()
    else
      changeset
    end
  end

  # An instance lives on a public domain and the team view is
  # deliberately symmetric — every new email must be on the
  # configured list (task 013). Applies to registration and to email
  # changes alike: this is the single door for a new address. `:open`
  # (the dev/test default) skips the check; prod runtime.exs always
  # sets the list, and an empty one means the door is closed.
  # A domain Swoosh cannot punycode would make every email to this
  # address exit at render time (task 038): refused here, by the same
  # check the mailer applies, so it never gets stored. Only checked when
  # the address is otherwise well-formed — one error per field.
  defp validate_encodable_domain(changeset) do
    email = get_change(changeset, :email)

    if is_binary(email) and is_nil(changeset.errors[:email]) and
         not Sponte.Mailer.encodable_address?(email) do
      add_error(changeset, :email, "is invalid", validation: :encodable_domain)
    else
      changeset
    end
  end

  defp validate_allowed_email(changeset) do
    with email when is_binary(email) <- get_change(changeset, :email),
         config when config != :open <-
           Application.get_env(:sponte, :allowed_registrations, :open),
         false <- allowed_email?(String.downcase(email), config) do
      add_error(changeset, :email, "registration is closed: this address is not on the list")
    else
      _ -> changeset
    end
  end

  defp allowed_email?(email, config) do
    domain = Keyword.get(config, :domain)

    email in Keyword.get(config, :emails, []) or
      (is_binary(domain) and String.ends_with?(email, "@" <> domain))
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  @doc """
  A user changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  def confirm_changeset(user) do
    now = DateTime.utc_now(:second)
    change(user, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no user or the user doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.
  """
  def valid_password?(%Sponte.Accounts.User{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end
end
