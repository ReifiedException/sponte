# async: false — changes the file limits in the application environment,
# holds the journal advisory lock for the whole test, and the blob-count
# assertions need the storage directory to themselves.
defmodule Sponte.FileLimitsTest do
  @moduledoc """
  Task 039: the per-file limit and the per-person quota are instance
  settings; the quota counts a person's own live files across all tasks.
  """

  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Coordination, FileLimits, Journal}
  alias Sponte.Journal.{AttachmentProjection, Event}
  alias SponteWeb.Vocabulary

  @kb 1024
  @mb 1024 * 1024

  # Small limits so the tests stay small: 1 MB per file, 1 MB per person.
  defp set_limits!(limits) do
    previous = Application.fetch_env!(:sponte, FileLimits)
    Application.put_env(:sponte, FileLimits, Keyword.merge(previous, limits))
    on_exit(fn -> Application.put_env(:sponte, FileLimits, previous) end)
  end

  defp scope(user), do: Scope.for_user(user)
  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user) do
    {:ok, [created, _]} = Coordination.create_task(scope(user), %{title: "Задача"})
    created.task_id
  end

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope(user), task_id, v(task_id))
    :ok
  end

  defp tmp_file!(bytes) do
    path = Path.join(System.tmp_dir!(), "sponte-limits-#{System.unique_integer([:positive])}")
    File.write!(path, :binary.copy("x", bytes))
    on_exit(fn -> File.rm(path) end)
    path
  end

  defp attach(user, task_id, bytes) do
    Coordination.attach_file(scope(user), task_id, v(task_id), %{
      filename: "файл.bin",
      content_type: "application/octet-stream",
      source_path: tmp_file!(bytes)
    })
  end

  defp blob_count do
    :sponte
    |> Application.fetch_env!(:storage)
    |> Keyword.fetch!(:root)
    |> Path.join("**/*")
    |> Path.wildcard()
    |> Enum.count(&File.regular?/1)
  end

  defp event_count, do: Repo.aggregate(Event, :count)

  describe "the file size limit is the instance setting" do
    test "a file over the setting is refused; one at the setting passes" do
      set_limits!(max_file_size_mb: 1, user_quota_mb: 10)
      user = user_fixture()
      task_id = create_task!(user)

      assert Coordination.max_file_size() == @mb
      assert {:error, :file_too_large} = attach(user, task_id, @mb + 1)
      assert {:ok, [_]} = attach(user, task_id, @mb)
    end

    test "changing the setting moves the limit" do
      set_limits!(max_file_size_mb: 2)
      user = user_fixture()
      task_id = create_task!(user)

      assert {:ok, [_]} = attach(user, task_id, @mb + 1)
    end

    test "the refusal phrase names the configured limit" do
      set_limits!(max_file_size_mb: 3)

      Gettext.with_locale(SponteWeb.Gettext, "en", fn ->
        assert Vocabulary.error_message(:file_too_large) ==
                 "The file is too big — the limit is 3 MB."
      end)
    end
  end

  describe "the quota per person" do
    setup do
      set_limits!(max_file_size_mb: 1, user_quota_mb: 1)
      user = user_fixture()
      %{user: user, task_id: create_task!(user)}
    end

    test "attachments within the quota pass, up to the last byte", %{user: user, task_id: task_id} do
      assert {:ok, _} = attach(user, task_id, 400 * @kb)
      assert {:ok, _} = attach(user, task_id, 624 * @kb)
      assert Coordination.files_used(scope(user)) == @mb
    end

    test "an attachment over the quota: refused, no event, no blob", %{
      user: user,
      task_id: task_id
    } do
      {:ok, _} = attach(user, task_id, 800 * @kb)
      {events, blobs, version} = {event_count(), blob_count(), v(task_id)}

      assert {:error, :file_quota_exceeded} = attach(user, task_id, 300 * @kb)

      assert event_count() == events
      assert blob_count() == blobs
      assert v(task_id) == version
      assert Coordination.files_used(scope(user)) == 800 * @kb
    end

    test "removing a file gives its space back", %{user: user, task_id: task_id} do
      {:ok, [attached]} = attach(user, task_id, 800 * @kb)
      assert {:error, :file_quota_exceeded} = attach(user, task_id, 300 * @kb)

      {:ok, _} =
        Coordination.remove_file(
          scope(user),
          task_id,
          v(task_id),
          attached.payload["attachment_id"]
        )

      assert {:ok, _} = attach(user, task_id, 300 * @kb)
    end

    test "redacting a file gives its space back", %{user: user, task_id: task_id} do
      {:ok, [attached]} = attach(user, task_id, 800 * @kb)
      assert {:error, :file_quota_exceeded} = attach(user, task_id, 300 * @kb)

      {:ok, _} =
        Coordination.redact_content(scope(user), task_id, v(task_id), attached.event_id, "секрет")

      assert {:ok, _} = attach(user, task_id, 300 * @kb)
    end

    test "other people's files do not count", %{user: user, task_id: task_id} do
      other = user_fixture()
      step_in!(other, task_id)
      {:ok, _} = attach(other, task_id, 900 * @kb)

      assert {:ok, _} = attach(user, task_id, 900 * @kb)
      assert Coordination.files_used(scope(user)) == 900 * @kb

      # The quota is live — it is the own 900 KB that count, nothing else.
      assert {:error, :file_quota_exceeded} = attach(user, task_id, 200 * @kb)
    end

    test "files in completed and archived tasks still count", %{user: user, task_id: task_id} do
      {:ok, _} = attach(user, task_id, 400 * @kb)
      step_in!(user, task_id)
      {:ok, _} = Coordination.complete_task(scope(user), task_id, v(task_id))

      archived = create_task!(user)
      {:ok, _} = attach(user, archived, 400 * @kb)
      step_in!(user, archived)
      {:ok, _} = Coordination.complete_task(scope(user), archived, v(archived))
      {:ok, _} = Coordination.archive_task(scope(user), archived, v(archived))

      other_task = create_task!(user)
      assert Coordination.files_used(scope(user)) == 800 * @kb
      assert {:error, :file_quota_exceeded} = attach(user, other_task, 300 * @kb)
    end

    test "the check runs inside the journal transaction", %{user: user, task_id: task_id} do
      {:ok, _} = attach(user, task_id, 800 * @kb)

      # A precondition that refuses rolls back everything after the lock.
      assert {:error, :file_quota_exceeded} =
               Journal.append_many(
                 %{actor_id: user.id, actor_kind: "user"},
                 task_id,
                 v(task_id),
                 [{"commented", %{text: "не потрапить у журнал"}}],
                 precondition: fn -> {:error, :file_quota_exceeded} end
               )

      refute Repo.exists?(
               from(e in Event, where: e.task_id == ^task_id and e.type == "commented")
             )

      assert Repo.aggregate(
               from(a in AttachmentProjection, where: a.attached_by == ^user.id),
               :count
             ) == 1
    end
  end

  describe "the refusal phrase (accepted table, task 039 §3.2)" do
    setup do
      set_limits!(user_quota_mb: 250)
      :ok
    end

    test "letter for letter in every language" do
      used = trunc(240.5 * @mb)

      expected = %{
        "en" => "Your files already take 240.5 of 250 MB — remove some to attach more.",
        # The phrase is the accepted one; the number is written with the
        # language's decimal separator (task 043).
        "uk" => "Ваші файли вже займають 240,5 з 250 МБ — приберіть зайві, щоб прикріпити ще.",
        "ru" => "Ваши файлы уже занимают 240,5 из 250 МБ — уберите лишние, чтобы прикрепить ещё."
      }

      for {locale, phrase} <- expected do
        Gettext.with_locale(SponteWeb.Gettext, locale, fn ->
          assert Vocabulary.error_message({:file_quota_exceeded, used}) == phrase
        end)
      end
    end
  end

  describe "configuration" do
    test "without variables the defaults hold: 10 MB per file, 250 MB per person" do
      assert Application.fetch_env!(:sponte, FileLimits) |> Enum.sort() ==
               [max_file_size_mb: 10, user_quota_mb: 250]

      assert FileLimits.runtime_config(fn _ -> nil end) == []
    end

    test "a valid variable overrides its setting" do
      env = %{"MAX_FILE_SIZE_MB" => "5", "USER_FILE_QUOTA_MB" => " 1000 "}

      assert FileLimits.runtime_config(&env[&1]) |> Enum.sort() ==
               [max_file_size_mb: 5, user_quota_mb: 1000]
    end

    test "a malformed value of either variable refuses to start, naming it" do
      for var <- ["MAX_FILE_SIZE_MB", "USER_FILE_QUOTA_MB"],
          bad <- ["", "0", "-1", "1.5", "10MB", "ten", "1 0", "0x10"] do
        error =
          assert_raise ArgumentError, fn ->
            FileLimits.runtime_config(&if(&1 == var, do: bad))
          end

        assert error.message =~ "#{var} must be a whole number of megabytes"
        assert error.message =~ inspect(bad)
      end
    end

    test "config/runtime.exs reads the variables" do
      on_exit(fn -> System.delete_env("USER_FILE_QUOTA_MB") end)

      System.put_env("USER_FILE_QUOTA_MB", "500")
      config = Config.Reader.read!("config/runtime.exs", env: :test, target: :host)
      assert config[:sponte][FileLimits][:user_quota_mb] == 500

      System.put_env("USER_FILE_QUOTA_MB", "0")

      assert_raise ArgumentError, ~r/USER_FILE_QUOTA_MB/, fn ->
        Config.Reader.read!("config/runtime.exs", env: :test, target: :host)
      end
    end
  end
end
