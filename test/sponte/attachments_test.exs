# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test, and the blob-count
# assertions need the storage directory to themselves.
defmodule Sponte.AttachmentsTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Board, Coordination, Journal, Storage}
  alias Sponte.Journal.TaskProjection

  defp scope(user), do: Scope.for_user(user)

  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user, attrs \\ %{}) do
    {:ok, [created, _]} =
      Coordination.create_task(scope(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope(user), task_id, v(task_id))
    :ok
  end

  defp tmp_file!(content) do
    path =
      Path.join(
        System.tmp_dir!(),
        "sponte-attach-#{System.unique_integer([:positive])}"
      )

    File.write!(path, content)
    on_exit(fn -> File.rm(path) end)
    path
  end

  defp attach!(user, task_id, filename, content \\ "вміст файлу") do
    {:ok, [event]} =
      Coordination.attach_file(scope(user), task_id, v(task_id), %{
        filename: filename,
        content_type: "application/pdf",
        source_path: tmp_file!(content)
      })

    event
  end

  defp storage_root do
    Keyword.fetch!(Application.fetch_env!(:sponte, :storage), :root)
  end

  defp blob_count do
    storage_root()
    |> Path.join("**/*")
    |> Path.wildcard()
    |> Enum.count(&File.regular?/1)
  end

  describe "прикрепление" do
    test "наблюдатель-заказчик прикрепляет к своему запросу; блоб и метаданные на месте" do
      requester = user_fixture()
      task_id = create_task!(requester, %{title: "Запит із документами"})

      event = attach!(requester, task_id, "кошторис.pdf", "PDF-вміст")

      assert event.type == "file_attached"
      assert event.payload["filename"] == "кошторис.pdf"
      assert event.payload["size"] == byte_size("PDF-вміст")

      assert event.payload["sha256"] ==
               :crypto.hash(:sha256, "PDF-вміст") |> Base.encode16(case: :lower)

      # the event never exists without its blob
      assert {:ok, path} = Storage.path(event.payload["storage_key"])
      assert File.read!(path) == "PDF-вміст"

      assert [file] = Board.task_view(scope(requester), task_id).files
      assert file.filename == "кошторис.pdf"
      assert file.attached_by == requester.id
    end

    test "бывший участник не прикрепляет; посторонний тоже" do
      requester = user_fixture()
      former = user_fixture()
      outsider = user_fixture()

      task_id = create_task!(requester)
      step_in!(former, task_id)
      {:ok, _} = Coordination.my_part_done(scope(former), task_id, v(task_id), leave: true)

      meta = %{filename: "х.pdf", content_type: nil, source_path: tmp_file!("х")}

      assert {:error, :not_allowed} =
               Coordination.attach_file(scope(former), task_id, v(task_id), meta)

      assert {:error, :not_allowed} =
               Coordination.attach_file(scope(outsider), task_id, v(task_id), meta)
    end

    test "прикрепление двигает last_activity_at" do
      requester = user_fixture()
      task_id = create_task!(requester)
      before_attach = Repo.get!(TaskProjection, task_id).last_activity_at

      event = attach!(requester, task_id, "звіт.pdf")

      assert Repo.get!(TaskProjection, task_id).last_activity_at == event.occurred_at
      refute Repo.get!(TaskProjection, task_id).last_activity_at == before_attach
    end

    test "сверх лимита — мягкий отказ, блоб не пишется" do
      requester = user_fixture()
      task_id = create_task!(requester)

      # a sparse file one byte over the limit — cheap to create
      path = tmp_file!("")
      {:ok, fd} = :file.open(path, [:write])
      {:ok, _} = :file.position(fd, Coordination.max_file_size() + 1)
      :ok = :file.write(fd, "x")
      :ok = :file.close(fd)

      count = blob_count()

      assert {:error, :file_too_large} =
               Coordination.attach_file(scope(requester), task_id, v(task_id), %{
                 filename: "величезний.bin",
                 content_type: nil,
                 source_path: path
               })

      assert blob_count() == count
      refute Enum.any?(Journal.task_events(task_id), &(&1.type == "file_attached"))
    end

    test "порядок записи: блоб до события — конфликт версии оставляет сироту, но не событие" do
      requester = user_fixture()
      task_id = create_task!(requester)
      count = blob_count()

      # a stale expected_version collides with an already taken slot
      assert {:error, :version_conflict} =
               Coordination.attach_file(scope(requester), task_id, v(task_id) - 1, %{
                 filename: "сирота.pdf",
                 content_type: nil,
                 source_path: tmp_file!("осиротілий вміст")
               })

      # the blob went first (an orphan is acceptable), the event did not
      assert blob_count() == count + 1
      refute Enum.any?(Journal.task_events(task_id), &(&1.type == "file_attached"))
    end
  end

  describe "удаление" do
    test "убрать может только прикрепивший; факт остаётся, блоб стирается" do
      requester = user_fixture()
      other = user_fixture()
      task_id = create_task!(requester)
      step_in!(other, task_id)

      event = attach!(requester, task_id, "чернетка.pdf")
      attachment_id = event.payload["attachment_id"]

      assert {:error, :not_allowed} =
               Coordination.remove_file(scope(other), task_id, v(task_id), attachment_id)

      {:ok, [removal]} =
        Coordination.remove_file(scope(requester), task_id, v(task_id), attachment_id)

      assert removal.type == "file_removed"
      assert removal.payload["target_event_id"] == event.event_id

      # the blob is gone, the projection keeps the fact
      assert Storage.path(event.payload["storage_key"]) == {:error, :not_found}
      assert Board.task_view(scope(requester), task_id).files == []
      assert Board.attachment(scope(requester), task_id, attachment_id) == nil

      # a second removal is a soft refusal, not a crash
      assert {:error, :file_not_found} =
               Coordination.remove_file(scope(requester), task_id, v(task_id), attachment_id)
    end

    test "redaction файла: блоб стёрт, скачивание умирает вместе с именем" do
      requester = user_fixture()
      task_id = create_task!(requester)

      event = attach!(requester, task_id, "оффер_Іванову.pdf")
      attachment_id = event.payload["attachment_id"]

      {:ok, _} =
        Coordination.redact_content(
          scope(requester),
          task_id,
          v(task_id),
          event.event_id,
          "ім'я файлу — витік"
        )

      assert Storage.path(event.payload["storage_key"]) == {:error, :not_found}
      assert Board.attachment(scope(requester), task_id, attachment_id) == nil
      assert Board.task_view(scope(requester), task_id).files == []
    end
  end

  describe "скачивание — чтение Board.attachment/3" do
    test "видящий скачивает (бывший включительно); непричастный неотличим от несуществующего" do
      requester = user_fixture()
      former = user_fixture()
      outsider = user_fixture()

      task_id = create_task!(requester)
      step_in!(former, task_id)
      {:ok, _} = Coordination.my_part_done(scope(former), task_id, v(task_id), leave: true)

      event = attach!(requester, task_id, "звіт.pdf")
      attachment_id = event.payload["attachment_id"]

      assert %{filename: "звіт.pdf"} = Board.attachment(scope(requester), task_id, attachment_id)
      assert %{filename: "звіт.pdf"} = Board.attachment(scope(former), task_id, attachment_id)

      missing = Journal.new_id()
      assert Board.attachment(scope(outsider), task_id, attachment_id) == nil
      assert Board.attachment(scope(outsider), task_id, missing) == nil
      assert Board.attachment(scope(requester), task_id, missing) == nil
    end
  end
end
