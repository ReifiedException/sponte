defmodule Sponte.Notifications.ImmediateWorker do
  @moduledoc """
  Minute cron job: move the journal cursor and send the immediate
  emails. The `notifications` queue runs one job at a time, so the
  consumer never overlaps itself.
  """

  use Oban.Worker, queue: :notifications

  @impl Oban.Worker
  def perform(_job) do
    Sponte.Notifications.deliver_immediate()
    :ok
  end
end
