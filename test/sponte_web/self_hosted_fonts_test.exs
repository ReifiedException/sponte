defmodule SponteWeb.SelfHostedFontsTest do
  @moduledoc """
  The interface fonts are served from `priv/static/fonts` (task 037).
  Pins that the stylesheet pulls nothing from another host, that every
  `@font-face` points at a file the endpoint actually serves, and that
  `priv/static/fonts/README.md` records the true checksum of every file
  shipped there.
  """

  use SponteWeb.ConnCase, async: true

  @css_path "assets/css/app.css"
  @fonts_dir "priv/static/fonts"

  defp css, do: File.read!(@css_path)

  defp font_urls do
    for [_, path] <- Regex.scan(~r{url\(\s*["']?(/fonts/[^"')\s]+)["']?\s*\)}, css()), do: path
  end

  test "the stylesheet imports and loads nothing from another host" do
    refute css() =~ ~r{@import\s+url\(\s*["']?(https?:)?//}i
    refute css() =~ ~r{url\(\s*["']?(https?:)?//}i
  end

  test "every @font-face file is served by the endpoint as woff2", %{conn: conn} do
    # Guards against passing vacuously: the seven faces of the design.
    assert length(font_urls()) == 7

    for path <- font_urls() do
      conn = get(conn, path)
      assert conn.status == 200, "#{path} is not served"
      assert [type] = get_resp_header(conn, "content-type")
      assert type =~ "font/woff2", "#{path} served as #{type}"
    end
  end

  test "every shipped font is used, and nothing else is shipped as a font" do
    shipped = @fonts_dir |> Path.join("*.woff2") |> Path.wildcard() |> Enum.map(&Path.basename/1)
    used = Enum.map(font_urls(), &Path.basename/1)

    assert Enum.sort(shipped) == Enum.sort(used)
  end

  test "the README records the actual sha256 of every font and license file" do
    readme = File.read!(Path.join(@fonts_dir, "README.md"))
    files = Path.wildcard(Path.join(@fonts_dir, "*.{woff2,txt}"))

    # Both families ship their license (SIL OFL 1.1 requires it).
    assert Enum.map(files, &Path.basename/1)
           |> Enum.filter(&String.ends_with?(&1, ".txt"))
           |> Enum.sort() ==
             ["OFL-IBM-Plex-Sans.txt", "OFL-Spectral.txt"]

    for file <- files do
      sha = :crypto.hash(:sha256, File.read!(file)) |> Base.encode16(case: :lower)
      name = Path.basename(file)

      assert readme =~ ~r/\| `#{Regex.escape(name)}` \|[^\n]*`#{sha}`/,
             "README has no row for #{name} with sha256 #{sha}"
    end
  end
end
