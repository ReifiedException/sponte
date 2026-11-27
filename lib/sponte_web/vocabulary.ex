defmodule SponteWeb.Vocabulary do
  @moduledoc """
  The product vocabulary at the UI boundary.

  This is the only place where computed structures from `Sponte.Board`
  become words for a person. No technical terms (event, dependency,
  participation, blocked) ever appear here. The msgids are the English
  wording of the prototype; the uk/ru dictionaries are hand-picked per
  language, not translated word for word — the source of truth is
  `design/board-prototype-v2.jsx`.
  """

  use Gettext, backend: SponteWeb.Gettext

  alias Sponte.Accounts.User
  alias Sponte.Journal.Event

  @doc "The visible name of a task state."
  def state_label(:moving), do: gettext("moving")
  def state_label(:waiting), do: gettext("waiting — reasons visible")
  def state_label(:cooling), do: gettext("cooling")
  def state_label(:cold), do: gettext("cold")
  def state_label(:completed), do: gettext("completed")

  @doc """
  The CSS class of a task state — the prototype's state keys
  (`stalled`, `done`) are kept so its stylesheet applies verbatim.
  """
  def state_class(:waiting), do: "stalled"
  def state_class(:completed), do: "done"
  def state_class(state) when state in [:moving, :cooling, :cold], do: Atom.to_string(state)

  @doc """
  The picture line: "2 работают, 1 ждёт · активность вчера" — assembled
  from the `Sponte.Board` picture structure in the viewer's language.
  """
  def picture_line(picture, now \\ DateTime.utc_now())

  def picture_line(%{state: :completed}, _now), do: gettext("task completed")

  def picture_line(picture, now) do
    counters =
      [
        picture.active_working > 0 &&
          ngettext("%{count} working", "%{count} working", picture.active_working),
        picture.active_waiting > 0 &&
          ngettext("%{count} waiting", "%{count} waiting", picture.active_waiting),
        picture.active_working + picture.active_waiting == 0 &&
          gettext("no active participants")
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(", ")

    counters <> " · " <> gettext("activity %{age}", age: age(picture.last_activity_at, now))
  end

  @doc ~S"""
  How long ago something happened: "щойно", "учора", "N днів тому".
  Calendar days in the zone of `now` — the viewer's (task 040).
  """
  def age(datetime, now \\ DateTime.utc_now()) do
    case Sponte.TimeZone.calendar_days(datetime, now) do
      days when days <= 0 ->
        case DateTime.diff(now, datetime, :hour) do
          hours when hours <= 0 -> gettext("just now")
          hours -> ngettext("%{count}h ago", "%{count}h ago", hours)
        end

      1 ->
        gettext("yesterday")

      days ->
        ngettext("%{count} day ago", "%{count} days ago", days)
    end
  end

  @doc ~S|How long something has been going on: "від сьогодні", "N днів".|
  def duration(days)
  def duration(0), do: gettext("since today")
  def duration(days), do: ngettext("%{count} day", "%{count} days", days)

  @doc ~S|The board subtitle date: "вівторок, 11 серпня" — in the zone of `now`, the viewer's (task 040).|
  def date_line(now \\ DateTime.utc_now()) do
    date = DateTime.to_date(now)

    gettext("%{weekday}, %{month} %{day}",
      weekday: weekday_name(Date.day_of_week(date)),
      month: month_name(date.month),
      day: date.day
    )
  end

  @doc """
  The subtitle under the board and overview titles: the date, followed
  by the instance note when the instance has one ("… · demo data").

  The single source for both screens. The kind of instance comes from
  `config :sponte, :instance_kind` (`INSTANCE_KIND` at boot, see
  `config/runtime.exs`); with nothing configured the line is the date
  alone, without a dangling separator.
  """
  def subtitle(now \\ DateTime.utc_now()) do
    case instance_note(Application.get_env(:sponte, :instance_kind)) do
      nil -> date_line(now)
      note -> date_line(now) <> " · " <> note
    end
  end

  # Tells an outsider that the people and tasks on screen are made up.
  defp instance_note(:demo), do: gettext("demo data")
  defp instance_note(_), do: nil

  @doc "Looks a user up in a `%{id => %User{}}` map and names them."
  def name_of(names, user_id), do: display_name(Map.get(names, user_id))

  @doc "A person's visible name; falls back to the email local part."
  def display_name(%User{name: name}) when is_binary(name) and name != "", do: name

  def display_name(%User{email: email}) do
    email |> String.split("@") |> hd()
  end

  def display_name(nil), do: "—"

  @doc """
  The derived horizon of task 017, phrased as a picture of parts —
  never as the task's due date: the people who spoke, the latest of
  their dates, and the honest count of those who did not.
  """
  def forecast_line(%{date: date, with_estimate: with_count, without_estimate: without}) do
    base =
      ngettext(
        "%{count} aims to finish their part by %{date}",
        "%{count} aim to finish their parts by %{date}",
        with_count,
        date: short_date(date)
      )

    case without do
      0 ->
        base

      count ->
        base <>
          " · " <> ngettext("%{count} without an estimate", "%{count} without an estimate", count)
    end
  end

  @doc "One participant's own estimate with its visible age (017)."
  def estimate_line(%{estimate_date: date, estimate_age_days: age}) do
    pgettext("they", "aims to be done by %{date}", date: short_date(date)) <>
      " · " <> said_ago(age)
  end

  defp said_ago(0), do: gettext("said today")
  defp said_ago(days), do: ngettext("said %{count} day ago", "said %{count} days ago", days)

  # -- Formatting by the person's language (task 043) ------------------------
  #
  # Three things that differ by language and nothing else: the quotes
  # around someone else's text, the short date, the decimal separator.
  # They follow the current Gettext locale — the person's language on a
  # page (SponteWeb.Locale), the recipient's in an email. The accepted
  # formats (task 043 §3):
  #
  #               en        uk       ru
  #   quotes      “text”    «text»   «text»
  #   short date  Dec 1     01.12    01.12
  #   decimal     1.5       1,5      1,5

  defp english?, do: Gettext.get_locale(SponteWeb.Gettext) == "en"

  @doc """
  The opening and closing quote of the person's language — for markup
  that has to put something between them, such as a link. Everything
  else uses `quoted/1`.
  """
  def quote_marks, do: if(english?(), do: {"“", "”"}, else: {"«", "»"})

  @doc ~S|Someone else's text in the person's quotes: “text” in English, «text» in Ukrainian and Russian.|
  def quoted(text) do
    {open, close} = quote_marks()
    open <> to_string(text) <> close
  end

  @doc ~S|A short date: "Dec 1" in English, "01.12" in Ukrainian and Russian.|
  def short_date(%Date{} = date) do
    if english?(),
      do: Calendar.strftime(date, "%b %-d"),
      else: Calendar.strftime(date, "%d.%m")
  end

  @doc """
  A number to one decimal place, shedding a whole number's ".0": "1.5"
  in English, "1,5" in Ukrainian and Russian; "25", not "25.0".
  """
  def decimal(value) when is_number(value) do
    text =
      case Float.round(value / 1, 1) do
        whole when whole == trunc(whole) -> Integer.to_string(trunc(whole))
        fraction -> Float.to_string(fraction)
      end

    if english?(), do: text, else: String.replace(text, ".", ",")
  end

  @doc ~S|A human file size: "2.4 MB", "512 KB", "80 B" — "2,4 МБ" in Ukrainian and Russian.|
  def file_size(bytes) when bytes >= 1024 * 1024,
    do: gettext("%{size} MB", size: decimal(bytes / (1024 * 1024)))

  def file_size(bytes) when bytes >= 1024,
    do: gettext("%{size} KB", size: decimal(bytes / 1024))

  def file_size(bytes), do: gettext("%{size} B", size: bytes)

  @doc "A human phrase for a refused or failed action — never a raw reason."
  def error_message(:version_conflict),
    do: gettext("Someone just changed the task. Take a look and try again.")

  def error_message(:not_allowed),
    do: gettext("You can't do this in the task right now.")

  def error_message(:invitation_not_found),
    do: gettext("This invitation has already been answered.")

  def error_message(:blocked_by_hard_link),
    do: gettext("Can't complete this yet: a task this one needs isn't finished.")

  def error_message(:not_waiting),
    do: gettext("The wait is already closed.")

  def error_message(:already_active),
    do: gettext("You're already working in this task.")

  def error_message(:already_participating),
    do: gettext("You're already in this task.")

  def error_message(:estimate_in_past),
    do: gettext("That day is already behind — name one ahead.")

  def error_message(:no_estimate),
    do: gettext("There is no estimate to withdraw.")

  def error_message(:file_too_large) do
    gettext("The file is too big — the limit is %{limit} MB.",
      limit: div(Sponte.Coordination.max_file_size(), 1024 * 1024)
    )
  end

  # The quota refusal (task 039) names how much the person's files take,
  # so it needs that number: `used` is in bytes, from
  # `Sponte.Coordination.files_used/1`.
  def error_message({:file_quota_exceeded, used}) do
    gettext("Your files already take %{used} of %{limit} MB — remove some to attach more.",
      used: decimal(used / (1024 * 1024)),
      limit: Sponte.FileLimits.user_quota_mb()
    )
  end

  def error_message(:file_not_found),
    do: gettext("The file is already gone.")

  def error_message(:reason_required),
    do: gettext("A reason is required.")

  def error_message(:already_in_circle),
    do: gettext("This person is already in the circle.")

  def error_message(:already_invited),
    do: gettext("This person already has an invitation to answer.")

  def error_message(_other), do: gettext("That didn't work.")

  @doc """
  The circle variant of `error_message/1`: the shared reasons speak of
  the circle, everything else falls through.
  """
  def circle_error_message(:not_allowed),
    do: gettext("You can't do this in the circle right now.")

  def circle_error_message(:version_conflict),
    do: gettext("Someone just changed the circle. Take a look and try again.")

  def circle_error_message(:invitation_not_found),
    do: error_message(:invitation_not_found)

  def circle_error_message(other), do: error_message(other)

  # -- Task links ------------------------------------------------------------

  @doc """
  The lead-in of a link line on the task page; the linked task's title
  follows as a link. `direction` is relative to the viewed task, as in
  `Sponte.Board.task_view/3`.
  """
  def link_line("soft", :needs_other), do: gettext("Will use the result of:")
  def link_line("soft", :needed_by_other), do: gettext("The result will come in handy in:")
  def link_line("hard", :needs_other), do: gettext("Can't be completed until this is done:")
  def link_line("hard", :needed_by_other), do: gettext("This task is needed for:")

  @doc """
  The whole line for a link whose other end the viewer does not see:
  the fact of the connection without a title, a name or a click
  (docs/visibility.md) — phrased in the language of involvement, never
  of access.
  """
  def hidden_link_line("soft", :needs_other),
    do: gettext("Will use the result of a task you're not in")

  def hidden_link_line("soft", :needed_by_other),
    do: gettext("The result will come in handy in a task you're not in")

  def hidden_link_line("hard", :needs_other),
    do: gettext("Can't be completed until a task you're not in is done")

  def hidden_link_line("hard", :needed_by_other),
    do: gettext("This task is needed for a task you're not in")

  # -- Circle of visibility --------------------------------------------------

  @doc """
  The fate of a not-accepted invitation, for the circle of visibility
  on the task page. Phrased around the invitation, not the person, so
  uk/ru stay grammatically clean without knowing anyone's gender.
  """
  def invitation_fate("pending"), do: gettext("invited — no answer yet")
  def invitation_fate("declined"), do: gettext("declined the invitation")
  def invitation_fate("redirected"), do: gettext("passed the invitation on")

  # -- Circles (task 022) ----------------------------------------------------

  @doc """
  The fate of a circle membership, for the roster. Phrased around the
  invitation or the presence, not the person — uk/ru stay clean
  without knowing anyone's gender. The words "group", "access",
  "rights", "member", "permission" never appear.
  """
  def circle_fate("pending"), do: gettext("invited — no answer yet")
  def circle_fate("member"), do: gettext("in the circle")
  def circle_fate("declined"), do: gettext("declined the invitation")
  def circle_fate("left"), do: gettext("no longer in the circle")

  @doc """
  One digest row about a held circle: the actor's name and what they
  answered. The digest goes to the holder, who is never the actor of
  these events, so the viewer's "You" form is not needed.
  """
  def circle_line(%Sponte.Circles.Event{} = event, ctx) do
    name_of(ctx.names, event.actor_id) <> " " <> circle_phrase(event.type)
  end

  defp circle_phrase("circle_invitation_accepted"),
    do: pgettext("circle", "entered the circle")

  defp circle_phrase("circle_invitation_declined"),
    do: pgettext("circle", "declined the invitation")

  defp circle_phrase("circle_left"), do: pgettext("circle", "left the circle")

  # -- Lens (task 023) -------------------------------------------------------

  @doc """
  The whole anonymous lens row: the fact of a task the holder is not
  in, its temperature and its activity age — nothing else may appear
  in it (no title, no names, no wait texts). "Standing" is the bare
  fact, deliberately without the "reasons visible" tail of the task
  states: the reasons are exactly what the holder does not see.
  """
  def lens_anonymous_line(%{state: state, last_activity_at: at}, now \\ DateTime.utc_now()) do
    gettext("a task you're not in") <>
      " · " <> lens_state(state) <> " · " <> gettext("activity %{age}", age: age(at, now))
  end

  defp lens_state(:waiting), do: gettext("standing")
  defp lens_state(state), do: state_label(state)

  @doc ~S|The member's entry count: "in 3 tasks". The only number the lens shows.|
  def lens_count(count), do: ngettext("in %{count} task", "in %{count} tasks", count)

  @doc "The neutral row for a member with no active tasks — wording, not a verdict."
  def lens_empty_line, do: gettext("isn't working in any task right now")

  # -- History ---------------------------------------------------------------

  @doc """
  The actor of a history row: the viewer's own events say "You", as
  the prototype does; anyone else is named.
  """
  def history_actor(%Event{actor_id: id}, %{viewer_id: id}), do: gettext("You")
  def history_actor(%Event{actor_id: id}, ctx), do: name_of(ctx.names, id)

  @doc """
  One history row for a person — the phrase after the actor's name.

  `ctx` carries everything a row may need: `names` and `titles` maps,
  `attachments` (`attachment_id => filename`, redacted ones absent),
  `revised` (`event_id => latest new text`), `redacted`
  (`event_id => the redacting event`), `viewer_id` and `now`.

  Redaction is irreversible in the UI: a redacted event contributes
  only "hidden <when>: <why>" — nothing from its payload reaches the
  caller. A revised event renders with its latest text and an
  "(edited)" mark; the revising event itself is a separate row that
  repeats no text.

  The uk/ru history speaks in the present tense — grammatically clean
  without knowing anyone's gender — and the verb form differs between
  a named actor and the viewer's own row ("входить" / "входите"), so
  every personal phrase exists in the "they" and "you" gettext
  contexts. English keeps its past-tense feed: both contexts fall back
  to the same msgid.
  """
  def history_line(%Event{} = event, ctx) do
    case ctx.redacted[event.event_id] do
      %Event{} = redaction ->
        gettext("hidden %{when}: %{reason}",
          when: age(redaction.occurred_at, ctx.now),
          reason: redaction.payload["reason"]
        )

      nil ->
        person =
          if event.actor_id && event.actor_id == ctx.viewer_id, do: :you, else: :they

        line = event_phrase(event, ctx, person)

        if Map.has_key?(ctx.revised, event.event_id) do
          line <> " " <> gettext("(edited)")
        else
          line
        end
    end
  end

  # One msgid, two grammatical persons via gettext contexts. The
  # macro keeps the msgid a compile-time literal for both calls.
  defmacrop for_person(person, msgid, bindings \\ Macro.escape(%{})) do
    quote do
      case unquote(person) do
        :you -> pgettext("you", unquote(msgid), unquote(bindings))
        _ -> pgettext("they", unquote(msgid), unquote(bindings))
      end
    end
  end

  # -- Reasoned entry (task 024) ---------------------------------------------

  @doc """
  The grounds of an entry row the viewer may see: `{circle_id, name}`
  pairs for the event's `circle_ids`, in payload order — only circles
  visible to the viewer (`ctx.circles`, built with
  `Sponte.Circles.circle_names/2`). An invisible circle contributes
  nothing: the row falls back to the bare "by circle right" fact,
  indistinguishable from there being no circle to see (semantics #6).
  """
  def circle_entry_grounds(%Event{type: "circle_entry"} = event, ctx) do
    circles = Map.get(ctx, :circles, %{})
    for id <- event.payload["circle_ids"] || [], name = circles[id], name != nil, do: {id, name}
  end

  @doc """
  The lead of an entry row when the viewer sees at least one grounding
  circle — the caller appends the circle name (as a link on the task
  page, plain text in the digest) and the reason. The English msgid is
  person-neutral; uk/ru add the reflexive in their they/you forms.
  """
  def circle_entry_lead(%Event{type: "circle_entry"} = event, ctx) do
    person = if event.actor_id && event.actor_id == ctx.viewer_id, do: :you, else: :they
    for_person(person, "opened the task by right of the circle")
  end

  # The two renditions of semantics #6: a viewer who sees a grounding
  # circle gets its name; one who does not gets the bare fact. The
  # reason is the actor's text either way.
  defp event_phrase(%Event{type: "circle_entry"} = e, ctx, person) do
    case circle_entry_grounds(e, ctx) do
      [] ->
        for_person(person, "opened the task by circle right: %{reason}",
          reason: e.payload["reason"]
        )

      grounds ->
        for_person(person, "opened the task by right of the circle") <>
          " " <>
          Enum.map_join(grounds, ", ", fn {_id, name} -> quoted(name) end) <>
          ": " <> e.payload["reason"]
    end
  end

  defp event_phrase(%Event{type: "task_created"}, _ctx, person),
    do: for_person(person, "created the task")

  defp event_phrase(%Event{type: "estimated", payload: %{"date" => nil}}, _ctx, person),
    do: for_person(person, "no longer gives a date")

  defp event_phrase(%Event{type: "estimated"} = e, _ctx, person),
    do:
      for_person(person, "aims to be done by %{date}",
        date: short_date(Date.from_iso8601!(e.payload["date"]))
      )

  defp event_phrase(%Event{type: "title_changed"} = e, ctx, person),
    do: for_person(person, "changed the title: “%{title}”", title: shown_text(e, ctx))

  defp event_phrase(%Event{type: "description_changed"}, _ctx, person),
    do: for_person(person, "updated the description")

  defp event_phrase(
         %Event{type: "participation_joined", payload: %{"role" => "active"}},
         _ctx,
         person
       ),
       do: for_person(person, "stepped in")

  defp event_phrase(%Event{type: "participation_joined"}, _ctx, person),
    do: for_person(person, "started watching the task")

  defp event_phrase(%Event{type: "participation_left"}, _ctx, person),
    do: for_person(person, "my part is done — stepped out")

  defp event_phrase(%Event{type: "role_changed", payload: %{"to" => "active"}}, _ctx, person),
    do: for_person(person, "got back to work")

  defp event_phrase(%Event{type: "role_changed"}, _ctx, person),
    do: for_person(person, "stayed on as a watcher")

  defp event_phrase(%Event{type: "invited"} = e, ctx, person),
    do: for_person(person, "invited %{name}", name: name_of(ctx.names, e.payload["invitee_id"]))

  defp event_phrase(%Event{type: "invite_accepted"}, _ctx, person),
    do: for_person(person, "accepted the invitation")

  defp event_phrase(%Event{type: "invite_declined"}, _ctx, person),
    do: for_person(person, "declined the invitation")

  defp event_phrase(%Event{type: "invite_redirected"} = e, ctx, person) do
    for_person(person, "redirected the invitation to %{name}",
      name: name_of(ctx.names, e.payload["to_user_id"])
    )
  end

  defp event_phrase(%Event{type: "waiting"} = e, ctx, person),
    do: for_person(person, "declared a wait: %{what}", what: shown_text(e, ctx))

  defp event_phrase(%Event{type: "waiting_resolved"}, _ctx, person),
    do: for_person(person, "closed the wait")

  defp event_phrase(%Event{type: "noted_time"} = e, ctx, person) do
    case shown_text(e, ctx) do
      nil ->
        for_person(person, "noted ~%{time} of work", time: time_amount(e.payload["minutes"]))

      note ->
        for_person(person, "noted ~%{time}: %{note}",
          time: time_amount(e.payload["minutes"]),
          note: note
        )
    end
  end

  defp event_phrase(%Event{type: "time_corrected"}, _ctx, person),
    do: for_person(person, "corrected the noted time")

  defp event_phrase(%Event{type: "commented"} = e, ctx, person),
    do: for_person(person, "commented: “%{text}”", text: shown_text(e, ctx))

  defp event_phrase(%Event{type: "file_attached"} = e, ctx, person),
    do: for_person(person, "attached a file: “%{name}”", name: shown_text(e, ctx))

  # The removal row borrows the name from the attach event via
  # `ctx.attachments`; a redacted attach event lends nothing, and the
  # row honestly says just "removed a file".
  defp event_phrase(%Event{type: "file_removed"} = e, ctx, person) do
    case ctx.attachments[e.payload["attachment_id"]] do
      nil -> for_person(person, "removed a file")
      name -> for_person(person, "removed the file “%{name}”", name: name)
    end
  end

  # "your" / "their" differ in English too, so these are distinct
  # msgids rather than contexts.
  defp event_phrase(%Event{type: "content_revised"}, _ctx, :you),
    do: gettext("revised your entry")

  defp event_phrase(%Event{type: "content_revised"}, _ctx, _person),
    do: gettext("revised their entry")

  defp event_phrase(%Event{type: "content_redacted"} = e, _ctx, :you),
    do: gettext("hid your entry: %{reason}", reason: e.payload["reason"])

  defp event_phrase(%Event{type: "content_redacted"} = e, _ctx, _person),
    do: gettext("hid their entry: %{reason}", reason: e.payload["reason"])

  defp event_phrase(%Event{type: "scope_extended"} = e, ctx, person),
    do: for_person(person, "extended the task: “%{text}”", text: shown_text(e, ctx))

  defp event_phrase(%Event{type: "linked"} = e, ctx, person) do
    case ctx.titles[e.payload["other_task_id"]] do
      nil -> for_person(person, "linked this task with another one")
      title -> for_person(person, "linked this task with “%{title}”", title: title)
    end
  end

  defp event_phrase(%Event{type: "unlinked"} = e, ctx, person) do
    case ctx.titles[e.payload["other_task_id"]] do
      nil -> for_person(person, "removed a link")
      title -> for_person(person, "removed the link with “%{title}”", title: title)
    end
  end

  defp event_phrase(%Event{type: "completed"}, _ctx, person),
    do: for_person(person, "completed the task")

  defp event_phrase(%Event{type: "reopened"} = e, ctx, person),
    do: for_person(person, "reopened the task: %{reason}", reason: shown_text(e, ctx))

  defp event_phrase(%Event{type: "archived"}, _ctx, person),
    do: for_person(person, "put the task in the archive")

  # The latest revision wins over the original payload. Only called for
  # events that are not redacted — `history_line/2` filters those out.
  defp shown_text(%Event{} = e, ctx), do: ctx.revised[e.event_id] || original_text(e)

  defp original_text(%Event{type: "title_changed"} = e), do: e.payload["title"]
  defp original_text(%Event{type: "file_attached"} = e), do: e.payload["filename"]
  defp original_text(%Event{type: "waiting"} = e), do: e.payload["description"]
  defp original_text(%Event{type: "noted_time"} = e), do: e.payload["note"]
  defp original_text(%Event{type: "commented"} = e), do: e.payload["text"]
  defp original_text(%Event{type: "scope_extended"} = e), do: e.payload["description"]
  defp original_text(%Event{type: "reopened"} = e), do: e.payload["reason"]
  defp original_text(_event), do: nil

  # "~3h" / "~45 min"; whole hours read as hours, the rest as minutes.
  defp time_amount(minutes) when is_integer(minutes) and minutes >= 60 and rem(minutes, 60) == 0,
    do: gettext("%{count}h", count: div(minutes, 60))

  defp time_amount(minutes) when is_integer(minutes),
    do: gettext("%{count} min", count: minutes)

  defp time_amount(_missing), do: gettext("some time")

  defp weekday_name(1), do: gettext("Monday")
  defp weekday_name(2), do: gettext("Tuesday")
  defp weekday_name(3), do: gettext("Wednesday")
  defp weekday_name(4), do: gettext("Thursday")
  defp weekday_name(5), do: gettext("Friday")
  defp weekday_name(6), do: gettext("Saturday")
  defp weekday_name(7), do: gettext("Sunday")

  defp month_name(1), do: gettext("January")
  defp month_name(2), do: gettext("February")
  defp month_name(3), do: gettext("March")
  defp month_name(4), do: gettext("April")
  defp month_name(5), do: gettext("May")
  defp month_name(6), do: gettext("June")
  defp month_name(7), do: gettext("July")
  defp month_name(8), do: gettext("August")
  defp month_name(9), do: gettext("September")
  defp month_name(10), do: gettext("October")
  defp month_name(11), do: gettext("November")
  defp month_name(12), do: gettext("December")
end
