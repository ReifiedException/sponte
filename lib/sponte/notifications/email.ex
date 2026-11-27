defmodule Sponte.Notifications.Email do
  @moduledoc """
  The notification emails — plain text, in the recipient's language,
  worded by the same product vocabulary as the UI (subjects reuse the
  board's phrases; event rows reuse `Vocabulary.history_line/2`).
  Emails are a UI boundary, which is why this module speaks through
  `SponteWeb.Gettext` — the dictionaries stay single.
  """

  use Gettext, backend: SponteWeb.Gettext
  use Phoenix.VerifiedRoutes, endpoint: SponteWeb.Endpoint, router: SponteWeb.Router

  import Swoosh.Email

  import SponteWeb.Vocabulary,
    only: [display_name: 1, history_actor: 2, history_line: 2, quoted: 1, state_label: 1]

  alias Sponte.Accounts.User
  alias Sponte.Journal.Event

  @doc """
  An invitation: who calls, into what, and their context. The link
  leads to the board — that is where the invitation is answered.
  """
  def invitation(%User{} = recipient, inviter, title, context) do
    in_language(recipient, fn ->
      body =
        compose([
          quoted(title),
          context && quoted(context),
          gettext("Answer on your board: %{url}", url: url(~p"/"))
        ])

      build(
        recipient,
        gettext("Sponte: %{name} invites you into a task", name: display_name(inviter)),
        body
      )
    end)
  end

  @doc """
  A circle invitation: who calls and into which circle. The link leads
  to the circles page — that is where the invitation is answered, and
  where the consent dialog spells out the full grant before accepting.
  """
  def circle_invitation(%User{} = recipient, holder, circle) do
    in_language(recipient, fn ->
      body =
        compose([
          quoted(circle.name),
          circle.description && quoted(circle.description),
          gettext("Answer on the circles page: %{url}", url: url(~p"/circles"))
        ])

      build(
        recipient,
        gettext("Sponte: %{name} asks you into a circle", name: display_name(holder)),
        body
      )
    end)
  end

  @doc "Someone declared a wait on the recipient."
  def waiting(%User{} = recipient, %Event{} = event, actor, title) do
    about_event(
      recipient,
      event,
      actor,
      title,
      fn -> gettext("Sponte: %{name} is waiting for you", name: display_name(actor)) end
    )
  end

  @doc "A task the recipient once worked in got reopened; the reason is inside."
  def reopened(%User{} = recipient, %Event{} = event, actor, title) do
    about_event(
      recipient,
      event,
      actor,
      title,
      fn -> gettext("Sponte: task reopened — %{title}", title: title) end
    )
  end

  @doc """
  The daily digest: what moved in the watched tasks (event rows in the
  vocabulary's words), what just went quiet, and — for a circle
  holder — the answers in their circles. The caller guarantees there
  is something to say.
  """
  def digest(%User{} = recipient, moved, quiet, circles, ctx) do
    in_language(recipient, fn ->
      moved_block =
        if moved != [] do
          [gettext("What moved:") | Enum.map(moved, &task_section(&1, ctx))]
        end

      quiet_block =
        if quiet != [] do
          [gettext("No movement:") | Enum.map(quiet, &quiet_line/1)]
        end

      circles_block =
        if circles != [] do
          [gettext("In your circles:") | Enum.map(circles, &circle_section(&1, ctx))]
        end

      body =
        compose(
          [moved_block, quiet_block, circles_block]
          |> Enum.reject(&is_nil/1)
          |> Enum.intersperse("")
        )

      # One neutral subject for every recipient — watcher, circle
      # holder or both; future digest blocks will not need a branch.
      build(recipient, gettext("Sponte: what happened over the day"), body)
    end)
  end

  # -- Internals -------------------------------------------------------------

  defp task_section(%{task: task, picture: picture, events: events}, ctx) do
    rows =
      Enum.map(events, fn e ->
        "  – #{history_actor(e, ctx)} #{history_line(e, ctx)}"
      end)

    Enum.join(
      ["#{quoted(task.title)} — #{state_label(picture.state)}"] ++
        rows ++ ["  #{url(~p"/tasks/#{task.task_id}")}"],
      "\n"
    )
  end

  defp quiet_line(%{task: task, picture: picture}) do
    "#{quoted(task.title)} — #{state_label(picture.state)}\n  #{url(~p"/tasks/#{task.task_id}")}"
  end

  # Answers in one held circle, in the vocabulary's words; the digest
  # goes to the holder, who is never the actor of these events.
  defp circle_section(%{circle: circle, events: events}, ctx) do
    rows = Enum.map(events, fn e -> "  – #{SponteWeb.Vocabulary.circle_line(e, ctx)}" end)

    Enum.join([quoted(circle.name)] ++ rows ++ ["  #{url(~p"/circles")}"], "\n")
  end

  # One event told to one person: the task, the actor's phrase in the
  # vocabulary's words, the link.
  defp about_event(recipient, %Event{} = event, actor, title, subject_fun) do
    in_language(recipient, fn ->
      ctx = %{
        names: %{},
        titles: %{},
        revised: %{},
        redacted: %{},
        viewer_id: recipient.id,
        # Emails have no browser: the instance zone (task 040).
        now: Sponte.TimeZone.now(Sponte.TimeZone.instance())
      }

      body =
        compose([
          quoted(title),
          "#{display_name(actor)} #{history_line(event, ctx)}",
          url(~p"/tasks/#{event.task_id}")
        ])

      build(recipient, subject_fun.(), body)
    end)
  end

  defp compose(parts) do
    parts
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp build(recipient, subject, body) do
    new()
    |> to(recipient.email)
    |> from(Application.fetch_env!(:sponte, :mail_from))
    |> subject(subject)
    |> text_body(body)
  end

  # The recipient's language decides every word — language is a
  # person's setting.
  defp in_language(%User{language: language}, fun) do
    Gettext.with_locale(SponteWeb.Gettext, language || "uk", fun)
  end
end
