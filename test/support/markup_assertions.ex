defmodule SponteWeb.MarkupAssertions do
  @moduledoc """
  Assertions about rendered markup shared by the LiveView tests.
  """

  import ExUnit.Assertions

  # Names that Tailwind or daisyUI own: a utility (`hidden`) or a
  # component (`card`, `link`, `btn`, `badge`, `toast`). The Sponte
  # stylesheet is scoped under `.sponte`, but scoping does not isolate
  # a class name — every property our rule leaves undeclared leaks in
  # from the library rule of the same name (tasks 025 and 027).
  @borrowed ~w(card link btn badge toast hidden)

  @doc """
  Refutes that any element inside `div.sponte` carries a class name
  owned by Tailwind or daisyUI. Fails if the page has no `div.sponte`
  at all, so the check cannot pass vacuously.
  """
  def refute_borrowed_classes(html) when is_binary(html) do
    tree = LazyHTML.from_fragment(html)

    assert tree |> LazyHTML.query("div.sponte") |> Enum.count() > 0,
           "expected the page to render inside div.sponte"

    offenders =
      for name <- @borrowed,
          node <- LazyHTML.query(tree, "div.sponte .#{name}"),
          do: {name, node |> LazyHTML.attribute("class") |> List.first()}

    assert offenders == [],
           "classes owned by Tailwind/daisyUI inside div.sponte: #{inspect(Enum.uniq(offenders))}"

    html
  end
end
