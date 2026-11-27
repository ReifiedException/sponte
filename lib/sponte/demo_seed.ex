defmodule Sponte.DemoSeed do
  @moduledoc """
  Demo data for a working instance: 8 mock people and 13 tasks that populate the
  owner's board — every zone, every state, history, links, a pending
  invitation and a wait aimed at the owner.

  Events happening "now" go through `Sponte.Coordination`, so permission
  checks and composite commands stay exercised. Backdated stories go
  through `Journal.append_many/4` directly: `occurred_at` rides in the
  payload (the journal strips it into the event), and adding an
  `occurred_at` option to half of the fixed-payload command signatures
  for a seeding-only need would smear a demo concern across the
  production API — task 009 explicitly allows this fallback. The
  payload shapes below mirror the commands; if a command's shape
  changes, the mirror must follow.

  Re-running refuses with `{:error, :already_seeded}`: the journal is
  append-only and there is no selective cleanup — to start over, the
  database is wiped wholesale. That price is deliberate.
  """

  import Ecto.Query

  alias Sponte.{Accounts, Coordination, Journal, Repo}
  alias Sponte.Accounts.{Scope, User}
  alias Sponte.Journal.Event

  # RFC 2606 addresses: notification emails to these are never
  # deliverable (example.com is reserved and accepts no mail).
  @mock_people [
    oksana: {"oksana.lytvyn@example.com", "Оксана Литвин", "uk"},
    dmytro: {"dmytro.savchenko@example.com", "Дмитро Савченко", "uk"},
    iryna: {"iryna.koval@example.com", "Ірина Коваль", "uk"},
    andrii: {"andrii.melnyk@example.com", "Андрій Мельник", "en"},
    solomiia: {"solomiia.chernenko@example.com", "Соломія Черненко", "uk"},
    taras: {"taras.bondarenko@example.com", "Тарас Бондаренко", "ru"},
    natalia: {"natalia.kravets@example.com", "Наталя Кравець", "en"},
    yurii: {"yurii.shevchuk@example.com", "Юрій Шевчук", "ru"}
  ]

  @doc """
  Seeds the demo around the existing owner account. Returns
  `{:ok, %{people, tasks, events}}`, `{:error, {:owner_not_found, email}}`
  or `{:error, :already_seeded}`. Atomic: a failure mid-story leaves
  nothing behind.
  """
  def run(owner_email) when is_binary(owner_email) do
    with {:ok, owner} <- find_owner(owner_email),
         :ok <- refuse_if_seeded() do
      Repo.transaction(fn -> seed(owner) end)
    end
  end

  defp find_owner(email) do
    case Accounts.get_user_by_email(email) do
      %User{} = owner -> {:ok, owner}
      nil -> {:error, {:owner_not_found, email}}
    end
  end

  defp refuse_if_seeded do
    if Repo.exists?(from u in User, where: like(u.email, "%@example.com")) do
      {:error, :already_seeded}
    else
      :ok
    end
  end

  # -- The scenario ----------------------------------------------------------

  defp seed(owner) do
    before_count = Repo.aggregate(Event, :count, :event_id)
    people = Map.new(@mock_people, fn {key, spec} -> {key, create_mock!(spec)} end)
    %{oksana: oksana, dmytro: dmytro, iryna: iryna, andrii: andrii} = people
    %{solomiia: solomiia, taras: taras, natalia: natalia, yurii: yurii} = people

    # 1. Moving; a mock waits on the owner (badge + one real email).
    t1 =
      create!(oksana, at(3), "Оновити прайс для дилерів",
        description: "Нові закупівельні ціни прийшли — перерахувати націнки, оновити PDF."
      )

    join!(oksana, t1, at(3))
    join!(owner, t1, at(2))
    comment!(oksana, t1, at(1), "Зібрала старі ціни в таблицю, чекаю нові націнки.")

    ok!(
      Coordination.declare_waiting(scope(oksana), t1, v(t1), %{
        on: "person",
        ref: owner.id,
        description: "фінальні націнки"
      })
    )

    # 2. Standing (the owner's own wait — his "waiting" zone).
    t2 = create!(owner, at(5), "Договір з новим постачальником")
    join!(owner, t2, at(5))
    comment!(owner, t2, at(3), "Надіслав чернетку договору юристам.")

    ok!(
      Coordination.declare_waiting(scope(owner), t2, v(t2), %{
        on: "external",
        description: "відповідь юристів",
        occurred_at: at(2)
      })
    )

    # 3–5. A cluster: soft link, hard link, and a standing dependency.
    t3 = create!(dmytro, at(4), "Налаштувати резервне копіювання")
    join!(dmytro, t3, at(4))
    join!(owner, t3, at(4))
    comment!(dmytro, t3, at(1), "Скрипт бекапу готовий, тестую відновлення.")

    t4 = create!(andrii, at(6), "Перенести сайт на новий хостинг")
    join!(andrii, t4, at(6))
    join!(taras, t4, at(6))
    comment!(taras, t4, at(2), "Список сервісів для перенесення готовий.")

    t5 = create!(natalia, at(6), "Обрати хостинг-провайдера")
    join!(natalia, t5, at(6))

    ok!(
      Coordination.declare_waiting(scope(natalia), t5, v(t5), %{
        on: "external",
        description: "тарифи від трьох провайдерів",
        occurred_at: at(3)
      })
    )

    ok!(Coordination.link_tasks(scope(dmytro), t3, v(t3), t4, "soft", "needs_other"))
    ok!(Coordination.link_tasks(scope(andrii), t4, v(t4), t5, "hard", "needs_other"))

    # 6. Moving, owner observes (created it — the requester watches).
    t6 = create!(owner, at(2), "Опитування клієнтів про доставку")
    join!(solomiia, t6, at(2))
    join!(natalia, t6, at(1))

    ok!(
      Coordination.comment(scope(solomiia), t6, v(t6), "Розіслала анкету першій сотні клієнтів.")
    )

    # 7. Cooling: no events for 6 days, no waits; owner observes.
    t7 = create!(yurii, at(9), "Оновити інструкції для складу")
    join!(yurii, t7, at(9))
    join!(owner, t7, at(9), "observer")
    comment!(yurii, t7, at(6), "Половина розділів переписана.")

    # 8. Cold: silent for 12 days; owner observes.
    t8 = create!(taras, at(20), "Аудит постачальників")
    join!(taras, t8, at(20))
    join!(owner, t8, at(20), "observer")
    comment!(taras, t8, at(14), "Зібрав документи по перших п'яти постачальниках.")

    append!(taras, t8, [
      {"scope_extended", %{description: "Додався склад у Львові", occurred_at: at(12)}}
    ])

    # 9. Completed and left alone.
    t9 = create!(iryna, at(15), "Акція до Дня міста")
    join!(iryna, t9, at(15))
    comment!(iryna, t9, at(12), "Банери затверджені, запускаємо.")
    append!(iryna, t9, [{"completed", %{occurred_at: at(10)}}])

    # 10. "My part is done" (role change) ≠ completion — and a reopen
    # with a reason. The reopener stays an observer (decision #3).
    t10 = create!(andrii, at(10), "Звіт за квартал")
    join!(andrii, t10, at(10))
    join!(solomiia, t10, at(9))
    comment!(solomiia, t10, at(8), "Моя частина по регіонах готова.")

    append!(solomiia, t10, [
      {"role_changed", %{from: "active", to: "observer", occurred_at: at(8)}}
    ])

    append!(andrii, t10, [{"completed", %{occurred_at: at(7)}}])

    ok!(
      Coordination.reopen_task(
        scope(solomiia),
        t10,
        v(t10),
        "Фінансисти просять розбивку по регіонах"
      )
    )

    # 11. The other exit: leaving entirely, work continues without her.
    t11 = create!(solomiia, at(8), "Каталог нових товарів")
    join!(solomiia, t11, at(8))
    join!(taras, t11, at(8))
    comment!(solomiia, t11, at(5), "Фото завантажені в каталог.")
    append!(solomiia, t11, [{"participation_left", %{occurred_at: at(4)}}])
    comment!(taras, t11, at(1), "Залишилось звести описи.")

    # 12. A pending invitation to the owner (the second real email).
    t12 = create!(iryna, at(1), "Інтеграція з Новою поштою")
    join!(iryna, t12, at(1))

    ok!(
      Coordination.invite(
        scope(iryna),
        t12,
        v(t12),
        owner.id,
        "Ти вже працював з їхнім API — потрібна твоя порада."
      )
    )

    # 13. One more moving task with the owner active.
    t13 = create!(owner, at(7), "Планування бюджету на наступний рік")
    join!(owner, t13, at(7))
    join!(dmytro, t13, at(6))

    ok!(
      Coordination.comment(scope(dmytro), t13, v(t13), "Зібрав цифри з відділів, зводжу таблицю.")
    )

    %{
      people: map_size(people),
      tasks: 13,
      events: Repo.aggregate(Event, :count, :event_id) - before_count
    }
  end

  # -- People ----------------------------------------------------------------

  defp create_mock!({email, name, language}) do
    {:ok, user} = Accounts.register_user(%{email: email})
    {:ok, user} = Accounts.update_user_name(user, %{name: name})
    {:ok, user} = Accounts.update_user_language(user, language)
    user |> User.confirm_changeset() |> Repo.update!()
  end

  # -- Journal helpers -------------------------------------------------------

  defp scope(user), do: Scope.for_user(user)
  defp v(task_id), do: Journal.current_version(task_id)

  defp ok!({:ok, value}), do: value

  defp append!(user, task_id, events) do
    {:ok, appended} =
      Journal.append_many(%{actor_id: user.id, actor_kind: "user"}, task_id, v(task_id), events)

    appended
  end

  # Mirrors `Coordination.create_task/2`: the task plus the requester's
  # observer join, both at the same backdated moment.
  defp create!(creator, at, title, opts \\ []) do
    task_id = Journal.new_id()
    attrs = %{title: title, occurred_at: at}

    attrs =
      if opts[:description], do: Map.put(attrs, :description, opts[:description]), else: attrs

    {:ok, _} =
      Journal.append_many(%{actor_id: creator.id, actor_kind: "user"}, task_id, 0, [
        {"task_created", attrs},
        {"participation_joined", %{role: "observer", occurred_at: at}}
      ])

    task_id
  end

  defp join!(user, task_id, at, role \\ "active") do
    append!(user, task_id, [{"participation_joined", %{role: role, occurred_at: at}}])
  end

  defp comment!(user, task_id, at, text) do
    append!(user, task_id, [{"commented", %{text: text, occurred_at: at}}])
  end

  # Whole days ago; events sharing a moment stay ordered by version.
  defp at(days_ago) do
    DateTime.utc_now()
    |> DateTime.add(-days_ago * 86_400, :second)
    |> DateTime.truncate(:second)
  end
end
