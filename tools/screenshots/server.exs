# The screenshot server (task 042). Started by tools/screenshots/run.sh:
#
#     SHOTS_OUT_JSON=/tmp/x.json PORT=4020 PHX_SERVER=true \
#       mix run --no-start tools/screenshots/server.exs
#
# Its own database, `sponte_shots`, dropped and rebuilt on every run —
# never `sponte_dev`. A small scenario written for the frames, in three
# language versions: one world per language, each with its own people,
# so every person sees only the tasks of their own language (visibility
# follows involvement). Times are relative to now, so the frames show a
# moving, a waiting, a cooling and a cold task. When ready it writes
# sign-in tokens and task ids to $SHOTS_OUT_JSON and serves until killed.

repo_config =
  :sponte
  |> Application.fetch_env!(Sponte.Repo)
  |> Keyword.put(:database, "sponte_shots")

Application.put_env(:sponte, Sponte.Repo, repo_config)

# No asset watchers: run.sh builds the assets once, before the server.
Application.put_env(
  :sponte,
  SponteWeb.Endpoint,
  Keyword.put(Application.fetch_env!(:sponte, SponteWeb.Endpoint), :watchers, [])
)

_ = Ecto.Adapters.Postgres.storage_down(repo_config)
:ok = Ecto.Adapters.Postgres.storage_up(repo_config)
{:ok, _, _} = Ecto.Migrator.with_repo(Sponte.Repo, &Ecto.Migrator.run(&1, :up, all: true))
{:ok, _} = Application.ensure_all_started(:sponte)

defmodule Shots.Scenario do
  @moduledoc false

  alias Sponte.{Accounts, Coordination, Journal, Repo}
  alias Sponte.Accounts.{Scope, User}

  # -- Texts: one version per interface language ---------------------------

  @texts %{
    "en" => %{
      people: %{
        maya: "Maya Lindqvist",
        daniel: "Daniel Okafor",
        priya: "Priya Raman",
        tom: "Tom Becker",
        elena: "Elena Ruiz",
        sam: "Sam Keller",
        nora: "Nora Haddad",
        leo: "Leo Marchetti"
      },
      price: "Update the dealer price list",
      price_desc: "New purchase prices are in — recalculate the markups and refresh the PDF.",
      price_comment: "Old prices are in the sheet. Waiting for the new markups.",
      price_wait: "final markups",
      contract: "Contract with the new supplier",
      contract_comment: "Sent the draft contract to the lawyers.",
      contract_wait: "a reply from the lawyers",
      backups: "Off-site backups",
      backups_comment: "The backup script is ready, testing the restore.",
      website: "Move the website",
      website_comment: "The list of services to move is ready.",
      provider: "Pick a host",
      provider_wait: "quotes from three providers",
      requirements: "Hosting requirements",
      requirements_comment: "Traffic and storage figures are in.",
      survey: "Customer survey on delivery",
      survey_comment: "Sent the questionnaire to the first hundred customers.",
      handbook: "Rewrite the warehouse handbook",
      handbook_comment: "Half of the chapters are rewritten.",
      audit: "Supplier audit",
      audit_comment: "Collected the paperwork for the first five suppliers.",
      carrier: "Carrier API integration",
      carrier_desc: "Print shipping labels straight from the order page.",
      carrier_invite:
        "You've worked with their API before — I need your eyes on the sign-in flow, a day at most.",
      budget: "Budget for next year",
      budget_desc: "One sheet per department, merged into a single plan.",
      budget_daniel: "Collected the numbers from every department, merging the sheet.",
      budget_maya: "The revenue forecast is in the sheet — that was my piece."
    },
    "uk" => %{
      people: %{
        maya: "Марія Ткачук",
        daniel: "Данило Олійник",
        priya: "Поліна Романюк",
        tom: "Тарас Бондар",
        elena: "Олена Руденко",
        sam: "Сергій Кравчук",
        nora: "Наталія Гнатюк",
        leo: "Левко Марченко"
      },
      price: "Оновити прайс для дилерів",
      price_desc: "Прийшли нові закупівельні ціни — перерахувати націнки й оновити PDF.",
      price_comment: "Старі ціни в таблиці. Чекаю на нові націнки.",
      price_wait: "остаточних націнок",
      contract: "Договір з новим постачальником",
      contract_comment: "Надіслала проєкт договору юристам.",
      contract_wait: "відповіді юристів",
      backups: "Резервні копії",
      backups_comment: "Скрипт копіювання готовий, перевіряю відновлення.",
      website: "Перенести сайт",
      website_comment: "Список сервісів для перенесення готовий.",
      provider: "Вибрати хостинг",
      provider_wait: "пропозицій від трьох провайдерів",
      requirements: "Вимоги до хостингу",
      requirements_comment: "Цифри трафіку й сховища зібрано.",
      survey: "Опитування клієнтів про доставку",
      survey_comment: "Розіслала анкету першій сотні клієнтів.",
      handbook: "Переписати інструкцію складу",
      handbook_comment: "Половину розділів переписано.",
      audit: "Аудит постачальників",
      audit_comment: "Зібрав документи перших п'яти постачальників.",
      carrier: "Інтеграція з API перевізника",
      carrier_desc: "Друкувати транспортні етикетки просто зі сторінки замовлення.",
      carrier_invite:
        "Ви вже працювали з їхнім API — подивіться, будь ласка, на вхід, це щонайбільше на день.",
      budget: "Бюджет на наступний рік",
      budget_desc: "Аркуш на кожен відділ, зведені в один план.",
      budget_daniel: "Зібрав цифри від усіх відділів, зводжу таблицю.",
      budget_maya: "Прогноз доходів у таблиці — це була моя частина."
    },
    "ru" => %{
      people: %{
        maya: "Мария Лебедева",
        daniel: "Даниил Орлов",
        priya: "Полина Романова",
        tom: "Тимофей Белов",
        elena: "Елена Руднева",
        sam: "Семён Ковалёв",
        nora: "Нина Гаврилова",
        leo: "Лев Марков"
      },
      price: "Обновить прайс для дилеров",
      price_desc: "Пришли новые закупочные цены — пересчитать наценки и обновить PDF.",
      price_comment: "Старые цены в таблице. Жду новые наценки.",
      price_wait: "окончательных наценок",
      contract: "Договор с новым поставщиком",
      contract_comment: "Отправила проект договора юристам.",
      contract_wait: "ответа юристов",
      backups: "Резервные копии",
      backups_comment: "Скрипт копирования готов, проверяю восстановление.",
      website: "Перенести сайт",
      website_comment: "Список сервисов для переноса готов.",
      provider: "Выбрать хостинг",
      provider_wait: "предложений от трёх провайдеров",
      requirements: "Требования хостинга",
      requirements_comment: "Цифры трафика и хранилища собраны.",
      survey: "Опрос клиентов о доставке",
      survey_comment: "Разослала анкету первой сотне клиентов.",
      handbook: "Переписать инструкцию склада",
      handbook_comment: "Половина глав переписана.",
      audit: "Аудит поставщиков",
      audit_comment: "Собрал документы первых пяти поставщиков.",
      carrier: "Интеграция с API перевозчика",
      carrier_desc: "Печатать транспортные этикетки прямо со страницы заказа.",
      carrier_invite:
        "Вы уже работали с их API — посмотрите, пожалуйста, вход, это максимум на день.",
      budget: "Бюджет на следующий год",
      budget_desc: "Лист на каждый отдел, сведённые в один план.",
      budget_daniel: "Собрал цифры от всех отделов, свожу таблицу.",
      budget_maya: "Прогноз доходов в таблице — это была моя часть."
    }
  }

  def languages, do: Map.keys(@texts)

  # -- Building blocks -------------------------------------------------------

  defp user!(lang, key, name) do
    {:ok, user} = Accounts.register_user(%{email: "#{lang}-#{key}@example.com"})
    {:ok, user} = Accounts.update_user_name(user, %{name: name})
    {:ok, user} = Accounts.update_user_language(user, lang)
    user |> User.confirm_changeset() |> Repo.update!()
  end

  defp scope(user), do: Scope.for_user(user)
  defp v(task_id), do: Journal.current_version(task_id)
  defp actor(user), do: %{actor_id: user.id, actor_kind: "user"}

  defp append!(user, task_id, events) do
    {:ok, appended} = Journal.append_many(actor(user), task_id, v(task_id), events)
    appended
  end

  # A task asked by `user` (who becomes its observer-requester).
  defp create!(user, at, title, description \\ nil) do
    task_id = Journal.new_id()
    attrs = %{title: title, occurred_at: at}
    attrs = if description, do: Map.put(attrs, :description, description), else: attrs

    {:ok, _} =
      Journal.append_many(actor(user), task_id, 0, [
        {"task_created", attrs},
        {"participation_joined", %{role: "observer", occurred_at: at}}
      ])

    task_id
  end

  defp join!(user, task_id, at, role \\ "active"),
    do: append!(user, task_id, [{"participation_joined", %{role: role, occurred_at: at}}])

  defp comment!(user, task_id, at, text),
    do: append!(user, task_id, [{"commented", %{text: text, occurred_at: at}}])

  defp wait!(user, task_id, at, attrs) do
    {:ok, _} =
      Coordination.declare_waiting(
        scope(user),
        task_id,
        v(task_id),
        Map.put(attrs, :occurred_at, at)
      )
  end

  # `task_id` needs `other`.
  defp link!(user, task_id, other, kind, at) do
    append!(user, task_id, [
      {"linked", %{other_task_id: other, kind: kind, direction: "needs_other", occurred_at: at}}
    ])
  end

  defp ago(days, hours \\ 0) do
    DateTime.utc_now()
    |> DateTime.add(-(days * 86_400 + hours * 3600), :second)
    |> DateTime.truncate(:second)
  end

  # -- The scenario ----------------------------------------------------------

  @doc """
  One language's world. Maya's board has all four zones filled and
  moving, waiting, cooling and cold tasks; Tom sees a hard chain and a
  soft link in the whole picture. Returns the ids the frames need.
  """
  def build(lang) do
    t = @texts[lang]
    p = Map.new(t.people, fn {key, name} -> {key, user!(lang, key, name)} end)

    # Moving; Priya waits on Maya — the badge on Maya's card.
    price = create!(p.priya, ago(3), t.price, t.price_desc)
    join!(p.priya, price, ago(3))
    join!(p.maya, price, ago(2))
    comment!(p.priya, price, ago(1), t.price_comment)
    wait!(p.priya, price, ago(1), %{on: "person", ref: p.maya.id, description: t.price_wait})

    # Maya's own wait — the "Waiting" zone.
    contract = create!(p.maya, ago(5), t.contract)
    join!(p.maya, contract, ago(5))
    comment!(p.maya, contract, ago(3), t.contract_comment)
    wait!(p.maya, contract, ago(2), %{on: "external", description: t.contract_wait})

    # The linked cluster: website → provider → requirements, backups ⇢ provider.
    # Titles of at most 20 characters: the graph shortens longer ones.
    requirements = create!(p.nora, ago(8), t.requirements)
    join!(p.nora, requirements, ago(8))
    join!(p.tom, requirements, ago(8), "observer")

    provider = create!(p.nora, ago(6), t.provider)
    join!(p.nora, provider, ago(6))
    join!(p.tom, provider, ago(6), "observer")

    website = create!(p.tom, ago(6), t.website)
    join!(p.tom, website, ago(6))
    join!(p.sam, website, ago(6))

    backups = create!(p.daniel, ago(4), t.backups)
    join!(p.daniel, backups, ago(4))
    join!(p.maya, backups, ago(4))
    join!(p.tom, backups, ago(4), "observer")

    link!(p.nora, provider, requirements, "hard", ago(6))
    link!(p.tom, website, provider, "hard", ago(5))
    # The soft link points at the provider, not the website: two arrows
    # met at the website's edge and the dashed one crossed a node.
    link!(p.daniel, backups, provider, "soft", ago(4))

    comment!(p.nora, requirements, ago(1), t.requirements_comment)
    wait!(p.nora, provider, ago(3), %{on: "external", description: t.provider_wait})
    comment!(p.sam, website, ago(2), t.website_comment)
    comment!(p.daniel, backups, ago(1), t.backups_comment)

    # Maya asked for it and watches it.
    survey = create!(p.maya, ago(2), t.survey)
    join!(p.elena, survey, ago(2))
    comment!(p.elena, survey, ago(0, 4), t.survey_comment)

    # Cooling: six quiet days.
    handbook = create!(p.leo, ago(9), t.handbook)
    join!(p.leo, handbook, ago(9))
    join!(p.maya, handbook, ago(9), "observer")
    comment!(p.leo, handbook, ago(6), t.handbook_comment)

    # Cold: two quiet weeks.
    audit = create!(p.sam, ago(20), t.audit)
    join!(p.sam, audit, ago(20))
    join!(p.maya, audit, ago(20), "observer")
    comment!(p.sam, audit, ago(14), t.audit_comment)

    # A pending invitation to Maya — the "Asked to step in" zone.
    carrier = create!(p.elena, ago(1), t.carrier, t.carrier_desc)
    join!(p.elena, carrier, ago(1))

    {:ok, _} =
      Coordination.invite(scope(p.elena), carrier, v(carrier), p.maya.id, t.carrier_invite)

    # The task page: picture, people, history, a link, an estimate.
    budget = create!(p.maya, ago(7), t.budget, t.budget_desc)
    join!(p.maya, budget, ago(7))
    join!(p.daniel, budget, ago(6))
    join!(p.priya, budget, ago(6), "observer")
    link!(p.maya, budget, price, "soft", ago(5))
    comment!(p.daniel, budget, ago(2), t.budget_daniel)
    comment!(p.maya, budget, ago(0, 6), t.budget_maya)

    {:ok, _} =
      Coordination.estimate(scope(p.daniel), budget, v(budget), Date.add(Date.utc_today(), 4))

    %{viewer: p.maya, graph_viewer: p.tom, task: budget}
  end
end

alias Sponte.Accounts.UserToken
alias Sponte.Repo

# One sign-in token per person who shoots (valid 15 minutes, single use).
token = fn user ->
  {encoded, user_token} = UserToken.build_email_token(user, "login")
  Repo.insert!(user_token)
  encoded
end

worlds =
  for lang <- Shots.Scenario.languages(), into: %{} do
    world = Shots.Scenario.build(lang)

    {lang,
     %{
       viewer: token.(world.viewer),
       graph_viewer: token.(world.graph_viewer),
       task: world.task
     }}
  end

File.write!(System.fetch_env!("SHOTS_OUT_JSON"), Jason.encode!(worlds))
IO.puts("shots: ready")
Process.sleep(:infinity)
