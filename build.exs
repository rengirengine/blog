# Static site generator for the blog. Every Markdown file in a subfolder of
# this directory becomes a post, rendered into the page layout of index.html,
# and the lists on the home page are filled with the newest posts and the
# archive. The finished site is written to _site/.
#
#     elixir build.exs
#
# The blog-builder repository has the same code split into one file per
# module.

defmodule Build do
  @moduledoc """
  Builds the whole site: copies the static files, converts every post into a
  page, fills the lists on the home page and writes the Atom feed.
  """
  alias Build.{Feed, Flip, Folder, Index, Layout, Names, Post, Text}

  @root __DIR__
  @out_name "_site"
  # Public address of the site. Feed entries need absolute links, so the feed
  # is written only when this is set.
  @url "https://canarikan.com/"
  # File name of the Atom feed. With @url set to "" no feed is written.
  @feed "feed.xml"
  # Number of posts in the feed.
  @feed_posts 20
  # Number of posts on the home page.
  @front 5
  # Number of posts in the "Recent posts" lists.
  @recent 5
  # Top-level files and folders that belong to the tooling, not to the site.
  @tooling ~w(node_modules venv __pycache__ package.json package-lock.json
              wrangler.toml wrangler.json wrangler.jsonc)
  # Cloudflare Pages reads these two files from the root of the output, so
  # they are published although their names start with an underscore.
  @cloudflare ~w(_headers _redirects)
  # Build scripts at the top level, including the older Python ones, are not
  # published.
  @scripts ~w(.exs .py)

  def main do
    index_path = Path.join(@root, "index.html")
    File.regular?(index_path) || die("no index.html next to build.exs")
    index = index_path |> File.read!() |> normalize_newlines()

    Index.slots(index, "tree") != [] ||
      die(~s(index.html needs <ul class="tree"></ul> where the file tree goes))

    layout = Layout.new(index)
    out = Path.join(@root, @out_name)
    File.rm_rf!(out)
    File.mkdir_p!(out)

    {sources, files} = @root |> walk("") |> Enum.split_with(&markdown?(elem(&1, 1)))
    Enum.each(files, fn {source, rel} -> copy(source, Path.join(out, rel)) end)
    {posts, drafts} = read_posts(sources, layout.ids, %{root: @root, out: out})

    top = Enum.reduce(posts, Folder.new(), &Folder.add(&2, &1.dirs, &1))
    names = Names.new(Folder.walk(top), drafts)
    {posts, warnings} = names.posts |> Enum.map(&Names.resolve(names, &1)) |> Enum.unzip()
    warnings |> List.flatten() |> Enum.each(&warn/1)

    {dated, undated} = Enum.split_with(posts, & &1.date)
    newest = Enum.sort_by(dated, &{-Date.to_gregorian_days(&1.date), Text.natural(&1.text)})
    undated = Enum.sort_by(undated, &Text.natural(&1.text))
    recent = Enum.take(newest, @recent)
    front = Enum.take(newest ++ undated, @front)
    pages = MapSet.new(["index.html" | Enum.map(posts, & &1.out)])

    [nil | posts]
    |> Enum.concat([nil])
    |> Enum.chunk_every(3, 1, :discard)
    |> Enum.each(fn [prev, post, next] ->
      write_page(out, post.out, Layout.page(layout, post, prev, next, recent), pages)
    end)

    index = if posts == [], do: index, else: Index.fill(index, "tree", &Index.tree(top, &1, &2))
    index = if front == [], do: index, else: Index.fill(index, "latest", &Index.front(front, &1, &2))

    index =
      if recent == [], do: index, else: Index.fill(index, "recent", &Index.recent(recent, &1, &2))

    write_page(out, "index.html", index, pages)

    cond do
      @url != "" ->
        feed = Feed.xml(layout, Enum.take(newest, @feed_posts), @url, @feed)
        write(Path.join(out, @feed), feed)

      String.contains?(index, ~s(href="#{@feed}")) ->
        warn("index.html links to #{@feed}, but URL is empty, so no feed was written")

      true ->
        :ok
    end

    IO.puts(
      "build.exs: #{count(length(posts), "post")} in " <>
        "#{count(Folder.subfolders(top), "folder")} -> #{@out_name}/"
    )
  end

  def normalize_newlines(text), do: text |> String.replace("\r\n", "\n") |> String.replace("\r", "\n")

  def warn(message), do: IO.puts(:stderr, "build.exs: warning: " <> message)

  def die(message) do
    IO.puts(:stderr, "build.exs: " <> message)
    System.halt(1)
  end

  defp count(n, word), do: "#{n} #{word}" <> if(n == 1, do: "", else: "s")

  # Every file to publish, as {source, path in the site}. A folder's own files
  # come first and its subfolders after them, each sorted by name. Hidden
  # files, names starting with "_" and symlinked folders are skipped, and so
  # are the tooling, the scripts and any Markdown file at the top level.
  defp walk(dir, rel_dir) do
    at_root = rel_dir == ""
    {dirs, files} = dir |> File.ls!() |> Enum.split_with(&File.dir?(Path.join(dir, &1)))

    files =
      files
      |> Enum.sort_by(&{Path.rootname(&1), not String.ends_with?(&1, ".md"), &1})
      |> Enum.reject(&skipped?(&1, at_root, false))
      |> Enum.map(&{Path.join(dir, &1), join(rel_dir, &1)})

    subfolders =
      dirs
      |> Enum.reject(&skipped?(&1, at_root, true))
      |> Enum.sort()
      |> Enum.reject(&symlink?(Path.join(dir, &1)))
      |> Enum.flat_map(&walk(Path.join(dir, &1), join(rel_dir, &1)))

    files ++ subfolders
  end

  defp join("", name), do: name
  defp join(dir, name), do: dir <> "/" <> name

  defp symlink?(path), do: match?({:ok, %File.Stat{type: :symlink}}, File.lstat(path))

  defp skipped?("." <> _, _at_root, _dir), do: true
  defp skipped?("_" <> _ = name, at_root, dir) do
    not (at_root and not dir and name in @cloudflare)
  end

  defp skipped?(name, true, dir) do
    name in @tooling or (not dir and (String.ends_with?(name, @scripts) or markdown?(name)))
  end

  defp skipped?(_name, false, _dir), do: false

  defp markdown?(name), do: name |> String.downcase() |> String.ends_with?([".md", ".markdown"])

  # Reads the posts in source order and returns {posts, drafts}. When two
  # sources map to the same page (hello.md and hello.markdown both become
  # hello.html), the first one is used and the second one is reported.
  defp read_posts(sources, ids, folders) do
    {posts, drafts, _seen} =
      Enum.reduce(sources, {[], [], %{}}, fn {source, rel}, {posts, drafts, seen} ->
        case read(source, rel, ids, folders) do
          :draft ->
            {posts, [rel | drafts], seen}

          {:ok, post} ->
            case Map.fetch(seen, post.out) do
              {:ok, first} ->
                warn("#{first} and #{rel} both become #{post.out}; keeping the first")
                {posts, drafts, seen}

              :error ->
                # The Markdown source is published as well, for the download link on the
                # post.
                copy(source, Path.join(folders.out, rel))
                {[post | posts], drafts, Map.put(seen, post.out, rel)}
            end
        end
      end)

    {Enum.reverse(posts), Enum.reverse(drafts)}
  end

  defp read(source, rel, ids, folders) do
    Post.read(source, rel, ids, folders)
  rescue
    error -> die("could not read #{rel}: #{Exception.message(error)}")
  end

  # Copies a file and keeps its permission bits and modification time.
  defp copy(source, destination) do
    File.mkdir_p!(Path.dirname(destination))
    File.cp!(source, destination)
    %File.Stat{mode: mode, mtime: mtime} = File.stat!(source)
    File.chmod!(destination, Bitwise.band(mode, 0o7777))
    File.touch!(destination, mtime)
  end

  defp write(path, content) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
  end

  # Writes a page together with its twin for the other theme (see Build.Flip).
  defp write_page(out, rel, html, pages) do
    Enum.each(Flip.pair(rel, html, pages), fn {path, page} -> write(Path.join(out, path), page) end)
  end
end

defmodule Build.Text do
  @moduledoc """
  String helpers used across the generator: HTML escaping and unescaping, URL
  encoding, sort keys and relative paths.
  """

  def esc(s) do
    s |> String.replace("&", "&amp;") |> String.replace("<", "&lt;") |> String.replace(">", "&gt;")
  end

  def esc_attr(s), do: s |> esc() |> String.replace("\"", "&quot;")

  @doc """
  Returns the text of an HTML fragment, with tags removed and character
  references decoded.
  """
  def plain(fragment), do: fragment |> String.replace(~r/<[^>]*>/, "") |> unescape_html()

  # Named character references: all of HTML 4 plus the HTML5 names for ASCII
  # characters, each followed by its code point in hex.
  @codes ~w(
    Aacute c1 aacute e1 Acirc c2 acirc e2 acute b4 AElig c6 aelig e6 Agrave c0 agrave e0 alefsym
    2135 Alpha 391 alpha 3b1 AMP 26 amp 26 and 2227 ang 2220 apos 27 Aring c5 aring e5 ast 2a
    asymp 2248 Atilde c3 atilde e3 Auml c4 auml e4 bdquo 201e Beta 392 beta 3b2 brvbar a6 bsol
    5c bull 2022 cap 2229 Ccedil c7 ccedil e7 cedil b8 cent a2 Chi 3a7 chi 3c7 circ 2c6 clubs
    2663 colon 3a comma 2c commat 40 cong 2245 COPY a9 copy a9 crarr 21b5 cup 222a curren a4
    Dagger 2021 dagger 2020 dArr 21d3 darr 2193 deg b0 Delta 394 delta 3b4 DiacriticalGrave 60
    diams 2666 divide f7 dollar 24 Eacute c9 eacute e9 Ecirc ca ecirc ea Egrave c8 egrave e8
    empty 2205 emsp 2003 ensp 2002 Epsilon 395 epsilon 3b5 equals 3d equiv 2261 Eta 397 eta 3b7
    ETH d0 eth f0 Euml cb euml eb euro 20ac excl 21 exist 2203 fnof 192 forall 2200 frac12 bd
    frac14 bc frac34 be frasl 2044 Gamma 393 gamma 3b3 ge 2265 grave 60 GT 3e gt 3e hArr 21d4
    harr 2194 Hat 5e hearts 2665 hellip 2026 Iacute cd iacute ed Icirc ce icirc ee iexcl a1
    Igrave cc igrave ec image 2111 infin 221e int 222b Iota 399 iota 3b9 iquest bf isin 2208
    Iuml cf iuml ef Kappa 39a kappa 3ba Lambda 39b lambda 3bb lang 27e8 laquo ab lArr 21d0 larr
    2190 lbrace 7b lbrack 5b lceil 2308 lcub 7b ldquo 201c le 2264 lfloor 230a lowast 2217
    lowbar 5f loz 25ca lpar 28 lrm 200e lsaquo 2039 lsqb 5b lsquo 2018 LT 3c lt 3c macr af mdash
    2014 micro b5 midast 2a middot b7 minus 2212 Mu 39c mu 3bc nabla 2207 nbsp a0 ndash 2013 ne
    2260 NewLine a ni 220b not ac notin 2209 nsub 2284 Ntilde d1 ntilde f1 Nu 39d nu 3bd num 23
    Oacute d3 oacute f3 Ocirc d4 ocirc f4 OElig 152 oelig 153 Ograve d2 ograve f2 oline 203e
    Omega 3a9 omega 3c9 Omicron 39f omicron 3bf oplus 2295 or 2228 ordf aa ordm ba Oslash d8
    oslash f8 Otilde d5 otilde f5 otimes 2297 Ouml d6 ouml f6 para b6 part 2202 percnt 25 period
    2e permil 2030 perp 22a5 Phi 3a6 phi 3c6 Pi 3a0 pi 3c0 piv 3d6 plus 2b plusmn b1 pound a3
    Prime 2033 prime 2032 prod 220f prop 221d Psi 3a8 psi 3c8 quest 3f QUOT 22 quot 22 radic
    221a rang 27e9 raquo bb rArr 21d2 rarr 2192 rbrace 7d rbrack 5d rceil 2309 rcub 7d rdquo
    201d real 211c REG ae reg ae rfloor 230b Rho 3a1 rho 3c1 rlm 200f rpar 29 rsaquo 203a rsqb
    5d rsquo 2019 sbquo 201a Scaron 160 scaron 161 sdot 22c5 sect a7 semi 3b shy ad Sigma 3a3
    sigma 3c3 sigmaf 3c2 sim 223c sol 2f spades 2660 sub 2282 sube 2286 sum 2211 sup 2283 sup1
    b9 sup2 b2 sup3 b3 supe 2287 szlig df Tab 9 Tau 3a4 tau 3c4 there4 2234 Theta 398 theta 3b8
    thetasym 3d1 thinsp 2009 THORN de thorn fe tilde 2dc times d7 trade 2122 Uacute da uacute fa
    uArr 21d1 uarr 2191 Ucirc db ucirc fb Ugrave d9 ugrave f9 uml a8 UnderBar 5f upsih 3d2
    Upsilon 3a5 upsilon 3c5 Uuml dc uuml fc verbar 7c vert 7c VerticalLine 7c weierp 2118 Xi 39e
    xi 3be Yacute dd yacute fd yen a5 Yuml 178 yuml ff Zeta 396 zeta 3b6 zwj 200d zwnj 200c
  )
  @named @codes
         |> Enum.chunk_every(2)
         |> Map.new(fn [name, hex] -> {name, <<String.to_integer(hex, 16)::utf8>>} end)

  # Names that HTML also accepts without the closing semicolon, as in &amp or
  # &copy.
  @legacy ~w(
    AElig AMP Aacute Acirc Agrave Aring Atilde Auml COPY Ccedil ETH Eacute Ecirc Egrave Euml GT
    Iacute Icirc Igrave Iuml LT Ntilde Oacute Ocirc Ograve Oslash Otilde Ouml QUOT REG THORN
    Uacute Ucirc Ugrave Uuml Yacute aacute acirc acute aelig agrave amp aring atilde auml brvbar
    ccedil cedil cent copy curren deg divide eacute ecirc egrave eth euml frac12 frac14 frac34
    gt iacute icirc iexcl igrave iquest iuml laquo lt macr micro middot nbsp not ntilde oacute
    ocirc ograve ordf ordm oslash otilde ouml para plusmn pound quot raquo reg sect shy sup1
    sup2 sup3 szlig thorn times uacute ucirc ugrave uml uuml yacute yen yuml
  )

  @entities @named
            |> Map.new(fn {name, char} -> {name <> ";", char} end)
            |> Map.merge(Map.take(@named, @legacy))

  # Numeric references that are not read as plain code points. Browsers map
  # 0x80-0x9F to Windows-1252, so &#128; is the euro sign. The table is the one
  # used by Python's html.unescape.
  @cp1252 %{
    0x00 => "\u{FFFD}", 0x0D => "\r", 0x80 => "\u{20AC}", 0x81 => "\u{81}", 0x82 => "\u{201A}",
    0x83 => "\u{192}", 0x84 => "\u{201E}", 0x85 => "\u{2026}", 0x86 => "\u{2020}",
    0x87 => "\u{2021}", 0x88 => "\u{2C6}", 0x89 => "\u{2030}", 0x8A => "\u{160}",
    0x8B => "\u{2039}", 0x8C => "\u{152}", 0x8D => "\u{8D}", 0x8E => "\u{17D}", 0x8F => "\u{8F}",
    0x90 => "\u{90}", 0x91 => "\u{2018}", 0x92 => "\u{2019}", 0x93 => "\u{201C}",
    0x94 => "\u{201D}", 0x95 => "\u{2022}", 0x96 => "\u{2013}", 0x97 => "\u{2014}",
    0x98 => "\u{2DC}", 0x99 => "\u{2122}", 0x9A => "\u{161}", 0x9B => "\u{203A}",
    0x9C => "\u{153}", 0x9D => "\u{9D}", 0x9E => "\u{17E}", 0x9F => "\u{178}"
  }

  @doc """
  Decodes named and numeric character references such as `&copy;` and
  `&#169;`, following the same rules as Python's `html.unescape`.
  """
  def unescape_html(s) do
    if String.contains?(s, "&") do
      Regex.replace(~r/&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[^\t\n\f <&#;]{1,32};?)/u, s, fn _, ref ->
        reference(ref)
      end)
    else
      s
    end
  end

  defp reference("#" <> number) do
    code =
      case number do
        <<x, hex::binary>> when x in ~c"xX" -> String.to_integer(String.trim_trailing(hex, ";"), 16)
        decimal -> String.to_integer(String.trim_trailing(decimal, ";"))
      end

    cond do
      Map.has_key?(@cp1252, code) -> @cp1252[code]
      code in 0xD800..0xDFFF or code > 0x10FFFF -> "\u{FFFD}"
      not_a_character?(code) -> ""
      true -> <<code::utf8>>
    end
  end

  defp reference(name) do
    case Map.fetch(@entities, name) do
      {:ok, char} -> char
      :error -> longest_prefix(name, byte_size(name) - 1)
    end
  end

  defp not_a_character?(code) do
    code in 0x01..0x08 or code == 0x0B or code in 0x0E..0x1F or code in 0x7F..0x9F or
      code in 0xFDD0..0xFDEF or Bitwise.band(code, 0xFFFE) == 0xFFFE
  end

  # An unknown name can still begin with a legacy one, so "&copy2026" decodes
  # to "©2026".
  defp longest_prefix(name, size) when size >= 2 do
    case Map.fetch(@entities, binary_part(name, 0, size)) do
      {:ok, char} -> char <> binary_part(name, size, byte_size(name) - size)
      :error -> longest_prefix(name, size - 1)
    end
  end

  defp longest_prefix(name, _size), do: "&" <> name

  @doc """
  Percent-encodes every byte except unreserved characters and those in
  `safe`, which by default holds only `/`.
  """
  def url_encode(s, safe \\ "/") do
    safe = String.to_charlist(safe)
    URI.encode(s, &(URI.char_unreserved?(&1) or &1 in safe))
  end

  @doc """
  Decodes `%XX` escapes. A `%` without two hex digits stays as it is, and
  invalid UTF-8 is replaced with U+FFFD.
  """
  def url_decode(s) do
    Regex.replace(~r/(?:%[0-9A-Fa-f]{2})+/, s, fn escapes ->
      escapes |> URI.decode() |> String.replace_invalid()
    end)
  end

  def casefold(s), do: s |> :string.casefold() |> IO.chardata_to_string()

  def words(s), do: String.split(s, ~r/\s+/u, trim: true)

  @doc "Collapses runs of whitespace into single spaces and trims both ends."
  def squeeze(s), do: s |> words() |> Enum.join(" ")

  def label_key(s), do: s |> squeeze() |> casefold()

  @doc """
  Sort key that compares digit runs as numbers, so `post 9` comes before
  `post 10`.
  """
  def natural(s) do
    ~r/[0-9]+/
    |> Regex.split(s, include_captures: true)
    |> Enum.map(fn part ->
      if Regex.match?(~r/\A[0-9]+\z/, part), do: String.to_integer(part), else: casefold(part)
    end)
  end

  @doc "Resolves `.`, `..` and repeated slashes in a relative path."
  def normpath(path) do
    path
    |> String.split("/")
    |> Enum.reduce([], fn
      part, parts when part in ["", "."] -> parts
      "..", [part | parts] when part != ".." -> parts
      part, parts -> [part | parts]
    end)
    |> case do
      [] -> "."
      parts -> parts |> Enum.reverse() |> Enum.join("/")
    end
  end

  @doc """
  Splits `s` at the first `sep` into `{before, after}`. Without `sep`, the
  second element is empty.
  """
  def partition(s, sep) do
    case String.split(s, sep, parts: 2) do
      [head, tail] -> {head, tail}
      [head] -> {head, ""}
    end
  end

  @doc """
  Splits `s` at the last `sep` into `{before, after}`. Without `sep`, the
  first element is empty.
  """
  def rpartition(s, sep) do
    case :binary.matches(s, sep) do
      [] ->
        {"", s}

      matches ->
        {at, size} = List.last(matches)
        {binary_part(s, 0, at), binary_part(s, at + size, byte_size(s) - at - size)}
    end
  end

  def drop_md_extension(name), do: Regex.replace(~r/\.(?:md|markdown)$/i, name, "")

  # The characters that Python's str.isspace() accepts, so that both versions
  # of the generator treat whitespace in the same way.
  @spaces [?\t, ?\n, ?\v, ?\f, ?\r, 0x1C, 0x1D, 0x1E, 0x1F, ?\s, 0x85, 0xA0, 0x1680] ++
            Enum.to_list(0x2000..0x200A) ++ [0x2028, 0x2029, 0x202F, 0x205F, 0x3000]

  def space?(char), do: char in @spaces

  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  def nice_date(date) do
    day = date.day |> Integer.to_string() |> String.pad_leading(2, "0")
    "#{day} #{Enum.at(@months, date.month - 1)} #{date.year}"
  end

  def time_tag(date), do: ~s(<time datetime="#{Date.to_iso8601(date)}">#{nice_date(date)}</time>)
end

defmodule Build.Image do
  @moduledoc """
  Reads the pixel size of a PNG, GIF, JPEG, WebP or SVG file from its header.
  The Markdown converter uses it to give every image width and height
  attributes.
  """
  import Bitwise

  # CSS pixels per unit, for SVG sizes written as "12pt" or "5cm".
  @units %{
    "" => 1,
    "px" => 1,
    "pt" => 4 / 3,
    "pc" => 16,
    "mm" => 96 / 25.4,
    "cm" => 96 / 2.54,
    "in" => 96
  }

  def size(path) do
    case File.read(path) do
      {:ok, data} -> size(data, path)
      {:error, _reason} -> nil
    end
  end

  defp size(<<0x89, "PNG\r\n", 0x1A, "\n", _length::32, "IHDR", w::32, h::32, _::binary>>, _path),
    do: {w, h}

  defp size(<<"GIF8", v, "a", w::little-16, h::little-16, _::binary>>, _path) when v in ~c"79",
    do: {w, h}

  defp size(<<"RIFF", _size::32, "WEBP", chunk::binary>>, _path), do: webp(chunk)
  defp size(<<0xFF, 0xD8, rest::binary>>, _path), do: jpeg(rest, false)

  defp size(data, path) do
    if path |> String.downcase() |> String.ends_with?([".svg", ".svgz"]),
      do: svg(binary_part(data, 0, min(byte_size(data), 65536)))
  end

  # The first chunk identifies the variant: VP8 (lossy), VP8L (lossless) or
  # VP8X (extended).
  defp webp(<<"VP8 ", _::binary-size(7), 0x9D, 0x01, 0x2A, w::little-16, h::little-16, _::binary>>),
    do: {band(w, 0x3FFF), band(h, 0x3FFF)}

  defp webp(<<"VP8L", _::binary-size(4), 0x2F, bits::little-32, _::binary>>),
    do: {band(bits, 0x3FFF) + 1, band(bsr(bits, 14), 0x3FFF) + 1}

  defp webp(<<"VP8X", _::binary-size(8), w::little-24, h::little-24, _::binary>>),
    do: {w + 1, h + 1}

  defp webp(_chunk), do: nil

  # Walks the JPEG segments up to the frame header. Phone cameras often store
  # portrait photos sideways together with an Exif orientation tag, and
  # browsers rotate them for display, so for orientations 5 to 8 the width
  # and height are swapped.
  defp jpeg(data, turned) do
    case marker(data) do
      {m, rest} when m == 0x01 or m in 0xD0..0xD8 -> jpeg(rest, turned)
      {m, <<size::16, rest::binary>>} when size >= 2 -> segment(m, size - 2, rest, turned)
      _ -> nil
    end
  end

  defp marker(<<0xFF, rest::binary>>), do: fill(rest)
  defp marker(<<_, rest::binary>>), do: marker(rest)
  defp marker(<<>>), do: nil

  defp fill(<<0xFF, rest::binary>>), do: fill(rest)
  defp fill(<<m, _::binary>>) when m in [0xD9, 0xDA], do: nil
  defp fill(<<m, rest::binary>>), do: {m, rest}
  defp fill(<<>>), do: nil

  defp segment(0xE1, size, rest, turned) do
    {body, rest} = take(rest, size)
    jpeg(rest, exif_orientation(body) in [5, 6, 7, 8] or turned)
  end

  defp segment(m, _size, rest, turned) when m in 0xC0..0xCF and m not in [0xC4, 0xC8, 0xCC] do
    case rest do
      <<_precision, h::16, w::16, _::binary>> -> if turned, do: {h, w}, else: {w, h}
      _ -> nil
    end
  end

  defp segment(_m, size, rest, turned), do: rest |> take(size) |> elem(1) |> jpeg(turned)

  defp take(data, size) when byte_size(data) >= size, do: :erlang.split_binary(data, size)
  defp take(data, _size), do: {data, <<>>}

  defp exif_orientation(<<"Exif", 0, 0, tiff::binary>>) do
    order =
      case tiff do
        <<"II", _::binary>> -> :little
        <<"MM", _::binary>> -> :big
        _ -> nil
      end

    with true <- order != nil,
         at when at != nil <- uint(tiff, 4, 4, order),
         count when count != nil <- uint(tiff, at, 2, order) do
      orientation(tiff, at, count, 0, order)
    else
      _ -> nil
    end
  end

  defp exif_orientation(_body), do: nil

  defp orientation(_tiff, _at, count, k, _order) when k >= count, do: nil

  defp orientation(tiff, at, count, k, order) do
    entry = at + 2 + 12 * k

    case uint(tiff, entry, 2, order) do
      0x0112 -> uint(tiff, entry + 8, 2, order)
      nil -> nil
      _tag -> orientation(tiff, at, count, k + 1, order)
    end
  end

  defp uint(data, at, size, order) when at >= 0 and at + size <= byte_size(data),
    do: :binary.decode_unsigned(binary_part(data, at, size), order)

  defp uint(_data, _at, _size, _order), do: nil

  defp svg(data) do
    with [tag] <- Regex.run(~r/<svg\b[^>]*>/i, data),
         tag = String.replace_invalid(tag),
         {:ok, w} <- svg_length(tag, "width"),
         {:ok, h} <- svg_length(tag, "height"),
         true <- w != 0 and h != 0 do
      {w, h}
    else
      _ -> nil
    end
  end

  defp svg_length(tag, name) do
    with [_, value] <- Regex.run(~r/(?<![\w:-])#{name}\s*=\s*["']([^"']*)["']/u, tag),
         [_, number | unit] <- Regex.run(~r/^\s*([0-9]*\.?[0-9]+)\s*(px|pt|pc|mm|cm|in)?\s*$/u, value) do
      {:ok, round_even(to_float(number) * @units[Enum.at(unit, 0, "")])}
    else
      _ -> :error
    end
  end

  defp to_float("." <> _ = number), do: to_float("0" <> number)

  defp to_float(number) do
    {value, _rest} = Float.parse(number)
    value
  end

  # Rounds half to even, like Python's round().
  defp round_even(x) do
    n = round(x)
    if abs(x - trunc(x)) == 0.5 and rem(n, 2) != 0, do: n - sign(x), else: n
  end

  defp sign(x) when x < 0, do: -1
  defp sign(_x), do: 1
end

defmodule Build.Markdown do
  @moduledoc """
  Markdown to HTML. The parser follows CommonMark for the most part and adds
  tables, task lists, ~~strikethrough~~, footnotes and [[wiki links]].

  The converter state is a struct that every step receives and returns,
  because later steps depend on what earlier ones found: link reference
  definitions, footnotes, the heading ids already taken, the headings for the
  table of contents, the number of images so far (all but the first are
  loaded lazily) and the wiki links.
  """
  import Build.Text

  defmodule Delim do
    @moduledoc false
    # A run of *, _ or ~ that can open or close emphasis. n counts the
    # characters not used yet, and orig keeps the original length, which the
    # "multiple of 3" rule needs.
    defstruct [:ch, :n, :orig, :open, :close]
  end

  defstruct [:fix_href, :find_image, :ids, shift: 0, refs: %{}, notes: %{}, note_order: [],
             headings: nil, images: 0, wikilinks: %{}]

  # Placeholder for the address of a [[link]]. The target is known only after
  # every post has been read, so Build.Names replaces the mark later.
  @wiki_mark "\u{E000}"
  @escapable ~c"!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
  @block_tags ~w(address article aside audio blockquote body canvas center dd details dialog
                 dir div dl dt embed fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6
                 head header hr html iframe legend li main menu nav object ol p picture pre
                 script section source style summary svg table tbody td textarea tfoot th
                 thead title tr track ul video)

  @doc """
  Creates a converter. Options:

    * `:fix_href` - function applied to every link address
    * `:find_image` - function from an image address to `{width, height}` or `nil`
    * `:shift` - number added to every heading level
    * `:taken_ids` - ids that headings must not use
  """
  def new(options \\ []) do
    %__MODULE__{
      fix_href: Keyword.get(options, :fix_href, & &1),
      find_image: Keyword.get(options, :find_image, fn _url -> nil end),
      shift: Keyword.get(options, :shift, 0),
      ids: MapSet.new(Keyword.get(options, :taken_ids, []))
    }
  end

  @doc """
  Converts a document and returns `{html, converter}`. The converter's
  `headings` then hold the table of contents as `[{level, id, text}]`, in
  page order.
  """
  def convert(md, text) do
    lines =
      text
      |> String.replace("\r\n", "\n")
      |> String.replace("\r", "\n")
      |> String.split("\n")
      |> Enum.map(&expand_tabs/1)

    {nodes, _gap, md} = parse(md, lines)
    {html, md} = render(%{md | headings: []}, nodes)
    toc = Enum.reverse(md.headings)

    if md.note_order == [] do
      {html, %{md | headings: toc}}
    else
      {notes, md} = render_notes(%{md | headings: nil}, 1, [])
      {html <> "\n" <> notes, %{md | headings: toc}}
    end
  end

  @doc "Replaces tabs with spaces, with a tab stop every four columns."
  def expand_tabs(line) do
    if String.contains?(line, "\t"), do: expand_tabs(line, 0, []), else: line
  end

  defp expand_tabs(<<"\t", rest::binary>>, column, acc) do
    pad = 4 - rem(column, 4)
    expand_tabs(rest, column + pad, [String.duplicate(" ", pad) | acc])
  end

  defp expand_tabs(<<c::utf8, rest::binary>>, column, acc),
    do: expand_tabs(rest, column + 1, [<<c::utf8>> | acc])

  defp expand_tabs(<<byte, rest::binary>>, column, acc),
    do: expand_tabs(rest, column + 1, [byte | acc])

  defp expand_tabs(<<>>, _column, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  # Line types

  def indent(line), do: byte_size(line) - byte_size(String.trim_leading(line, " "))

  defp blank?(line), do: String.trim(line) == ""

  @doc "Returns `{level, text}` for an ATX heading line such as `## Notes`, or `nil`."
  def atx(line) do
    case Regex.run(~r/^ {0,3}([#]{1,6})(?=[ \t]|$)[ \t]*(.*?)(?:(?<=[ \t])#+)?[ \t]*$/u, line) do
      [_, hashes, text] -> {byte_size(hashes), String.trim(text)}
      nil -> nil
    end
  end

  defp setext_level(line) do
    case Regex.run(~r/^ {0,3}(=+|-+)[ \t]*$/, line) do
      [_, "=" <> _] -> 1
      [_, _] -> 2
      nil -> nil
    end
  end

  defp hr?(line), do: Regex.match?(~r/^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$/, line)

  defp fence(line) do
    case Regex.run(~r/^( {0,3})(`{3,}|~{3,})(.*)$/u, line) do
      [_, _, "`" <> _, info] = m -> unless String.contains?(info, "`"), do: m
      m -> m
    end
  end

  defp closes_fence?(line, char, size) do
    case Regex.run(~r/^ {0,3}(`+|~+)[ \t]*$/, line) do
      [_, run] -> binary_part(run, 0, 1) == char and byte_size(run) >= size
      nil -> false
    end
  end

  defp quote_text(line) do
    case Regex.run(~r/^ {0,3}> ?(.*)$/u, line) do
      [_, text] -> text
      nil -> nil
    end
  end

  defp list_item(line), do: Regex.run(~r/^( {0,3})([*+-]|[0-9]{1,9}[.)])( +|$)(.*)$/u, line)

  defp html_start?(line) do
    Regex.match?(~r/^ {0,3}<!--/, line) or
      case Regex.run(~r"^ {0,3}</?([A-Za-z][A-Za-z0-9]*)(?=[ \t/>]|$)", line) do
        [_, tag] -> String.downcase(tag) in @block_tags
        nil -> false
      end
  end

  defp notedef(line), do: Regex.run(~r/^ {0,3}\[\^([^\]\s]+)\]:[ \t]?(.*)$/u, line)

  defp refdef(line) do
    Regex.run(
      ~r/^ {0,3}\[((?:[^\]\\]|\\.)+)\]:[ \t]*(<[^>\n]*>|\S+)(?:[ \t]+("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|\((?:[^)\\]|\\.)*\)))?[ \t]*$/u,
      line
    )
  end

  defp starts_block?(line) do
    indent(line) < 4 and
      (atx(line) != nil or fence(line) != nil or quote_text(line) != nil or hr?(line) or
         html_start?(line) or item_with_text?(line))
  end

  defp item_with_text?(line) do
    case list_item(line) do
      [_, _, _, _, text] -> not blank?(text)
      _ -> false
    end
  end

  defp table_start?([line, next | _]) do
    String.contains?(line, "|") and String.contains?(next, "|") and
      Regex.match?(~r/^ {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/, next) and
      length(split_row(line)) == length(split_row(next))
  end

  defp table_start?(_lines), do: false

  defp split_row(line) do
    row =
      case String.trim(line) do
        "|" <> rest -> rest
        row -> row
      end

    row =
      if String.ends_with?(row, "|") and not String.ends_with?(row, "\\|"),
        do: binary_part(row, 0, byte_size(row) - 1),
        else: row

    row
    |> String.split(~r/(?<!\\)\|/)
    |> Enum.map(&(&1 |> String.trim() |> String.replace("\\|", "|")))
  end

  # Block structure. The parser reads the lines one by one and keeps the nodes
  # found so far, the paragraph in progress, whether the previous line was
  # blank and whether any blocks were separated by a blank line, which makes a
  # list item loose.
  defp parse(md, lines), do: blocks(md, lines, %{nodes: [], para: [], blank: false, gap: false})

  defp blocks(md, [], acc) do
    acc = end_para(acc)
    {Enum.reverse(acc.nodes), acc.gap, md}
  end

  defp blocks(md, [line | rest] = lines, acc) do
    cond do
      blank?(line) ->
        blocks(md, rest, %{end_para(acc) | blank: true})

      # A line that can only continue the current paragraph.
      acc.para != [] and (indent(line) >= 4 or not starts_block?(line)) ->
        cond do
          level = setext_level(line) -> blocks(md, rest, setext(acc, level))
          table_start?(lines) -> block(md, lines, end_para(acc))
          true -> blocks(md, rest, %{acc | para: [line | acc.para]})
        end

      true ->
        block(md, lines, acc)
    end
  end

  defp block(md, [line | rest] = lines, acc) do
    cond do
      indent(line) >= 4 ->
        {code, rest} = indented_code(lines)
        blocks(md, rest, add(begin(acc), {:code, "", code}))

      m = fence(line) ->
        {node, rest} = fenced_code(m, rest)
        blocks(md, rest, add(start_block(acc), node))

      heading = atx(line) ->
        {level, text} = heading
        blocks(md, rest, add(start_block(acc), {:h, level, text}))

      acc.para != [] and setext_level(line) != nil ->
        blocks(md, rest, setext(acc, setext_level(line)))

      hr?(line) ->
        blocks(md, rest, add(start_block(acc), :hr))

      quote_text(line) ->
        {inner, rest} = take_quote(lines, [])
        {children, _gap, md} = parse(md, inner)
        blocks(md, rest, add(start_block(acc), {:quote, children}))

      list_start?(line, acc.para) ->
        {node, rest, md} = list(md, lines)
        blocks(md, rest, add(start_block(acc), node))

      html_start?(line) ->
        {html, rest} = html_block(lines)
        blocks(md, rest, add(start_block(acc), {:html, html}))

      table_start?(lines) ->
        {node, rest} = table(lines)
        blocks(md, rest, add(start_block(acc), node))

      acc.para != [] ->
        blocks(md, rest, %{acc | para: [line | acc.para]})

      m = notedef(line) ->
        [_, label, text] = m
        {body, rest} = note_lines(rest, [text])
        blocks(%{md | notes: Map.put_new(md.notes, label, body)}, rest, acc)

      m = refdef(line) ->
        blocks(define(md, m), rest, acc)

      true ->
        blocks(md, rest, %{begin(acc) | para: [line]})
    end
  end

  defp add(acc, node), do: %{acc | nodes: [node | acc.nodes]}

  defp begin(acc), do: %{acc | gap: acc.gap or (acc.blank and acc.nodes != []), blank: false}

  defp start_block(acc), do: acc |> end_para() |> begin()

  defp end_para(%{para: []} = acc), do: acc
  defp end_para(acc), do: %{add(acc, {:p, para_text(acc.para)}) | para: []}

  defp setext(acc, level), do: %{add(acc, {:h, level, para_text(acc.para)}) | para: []}

  defp para_text(para) do
    para |> Enum.reverse() |> Enum.map_join("\n", &String.trim_leading/1) |> String.trim_trailing()
  end

  defp define(md, [_, label, dest | title]) do
    key = label_key(label)

    if key == "" or Map.has_key?(md.refs, key) do
      md
    else
      dest = if String.starts_with?(dest, "<"), do: inner(dest), else: dest

      title =
        case title do
          [quoted] when quoted != "" -> unescape_md(binary_part(quoted, 1, byte_size(quoted) - 2))
          _ -> nil
        end

      %{md | refs: Map.put(md.refs, key, {unescape_md(dest), title})}
    end
  end

  # s without its first and last character.
  defp inner(s), do: s |> String.codepoints() |> Enum.slice(1..-2//1) |> Enum.join()

  defp indented_code(lines) do
    {block, rest} = Enum.split_while(lines, &(blank?(&1) or indent(&1) >= 4))
    {trailing, kept} = block |> Enum.reverse() |> Enum.split_while(&blank?/1)
    code = kept |> Enum.reverse() |> Enum.map_join("\n", &drop_chars(&1, 4))
    {code, Enum.reverse(trailing, rest)}
  end

  defp fenced_code([_, pad, mark, info], lines) do
    char = binary_part(mark, 0, 1)
    {code, rest} = Enum.split_while(lines, &(not closes_fence?(&1, char, byte_size(mark))))

    lang =
      case words(info) do
        [first | _] -> unescape_md(first)
        [] -> ""
      end

    {{:code, lang, Enum.map_join(code, "\n", &unindent(&1, byte_size(pad)))}, Enum.drop(rest, 1)}
  end

  defp take_quote([line | rest] = lines, inner) do
    case quote_text(line) do
      nil ->
        if not blank?(line) and not blank?(hd(inner)) and not starts_block?(line),
          do: take_quote(rest, [line | inner]),
          else: {Enum.reverse(inner), lines}

      text ->
        take_quote(rest, [text | inner])
    end
  end

  defp take_quote([], inner), do: {Enum.reverse(inner), []}

  defp list_start?(line, para) do
    case list_item(line) do
      # A list item interrupts a paragraph only if it has text, and an ordered
      # item only if it starts at 1.
      [_, _, marker, _, text] ->
        para == [] or not (blank?(text) or (ordered?(marker) and ordinal(marker) != 1))

      _ -> false
    end
  end

  defp ordered?(marker), do: String.ends_with?(marker, [".", ")"])
  defp ordinal(marker), do: marker |> binary_part(0, byte_size(marker) - 1) |> String.to_integer()

  defp list(md, [first | _] = lines) do
    [_, _, marker, _, _] = list_item(first)
    kind = binary_part(marker, byte_size(marker) - 1, 1)
    {items, loose, rest} = list_items(lines, kind, [], false)

    {items, {loose, md}} =
      Enum.map_reduce(items, {loose, md}, fn body, {loose, md} ->
        {children, gap, md} = parse(md, body)
        {children, {loose or gap, md}}
      end)

    start = if ordered?(marker), do: ordinal(marker), else: 1
    {{:list, ordered?(marker), start, loose, items}, rest, md}
  end

  # Collects the items of one list. The list continues while items with the
  # same kind of marker follow, and a blank line between two items makes it
  # loose, which puts every paragraph in its own <p>.
  defp list_items([line | rest] = lines, kind, items, loose) do
    with [_, lead, marker, spaces, text] <- list_item(line),
         false <- hr?(line),
         true <- String.ends_with?(marker, kind) do
      width = byte_size(lead) + byte_size(marker)

      {offset, first} =
        cond do
          blank?(text) -> {width + 1, ""}
          byte_size(spaces) > 4 -> {width + 1, String.duplicate(" ", byte_size(spaces) - 1) <> text}
          true -> {width + byte_size(spaces), text}
        end

      {body, blanks, rest} = item_lines(rest, offset, [first], [])
      items = [body |> Enum.drop(length(blanks)) |> Enum.reverse() | items]

      cond do
        blanks == [] -> list_items(rest, kind, items, loose)
        continues?(rest, kind) -> list_items(rest, kind, items, true)
        # Blank lines after the last item belong to whatever follows the list.
        true -> {Enum.reverse(items), loose, Enum.reverse(blanks, rest)}
      end
    else
      _ -> {Enum.reverse(items), loose, lines}
    end
  end

  defp list_items([], _kind, items, loose), do: {Enum.reverse(items), loose, []}

  # The lines of one item: its body in reverse order and the blank lines at
  # its end.
  defp item_lines([line | rest] = lines, offset, body, blanks) do
    cond do
      blank?(line) -> item_lines(rest, offset, ["" | body], [line | blanks])
      indent(line) >= offset -> item_lines(rest, offset, [drop_chars(line, offset) | body], [])
      hd(body) == "" or starts_block?(line) -> {body, blanks, lines}
      true -> item_lines(rest, offset, [line | body], [])
    end
  end

  defp item_lines([], _offset, body, blanks), do: {body, blanks, []}

  defp continues?([line | _], kind) do
    case list_item(line) do
      [_, _, marker, _, _] -> not hr?(line) and String.ends_with?(marker, kind)
      nil -> false
    end
  end

  defp continues?([], _kind), do: false

  defp html_block([first | _] = lines) do
    ending =
      cond do
        String.starts_with?(String.trim_leading(first), "<!--") ->
          &String.contains?(&1, "-->")

        raw = Regex.run(~r/^ {0,3}<(script|pre|style|textarea)(?=[ \t>]|$)/i, first) ->
          closing = "</#{raw |> Enum.at(1) |> String.downcase()}>"
          &(&1 |> String.downcase() |> String.contains?(closing))

        true ->
          nil
      end

    {html, rest} = take_html(lines, ending, [])
    {Enum.join(html, "\n"), rest}
  end

  # An HTML block without a specific end condition ends at the next blank
  # line.
  defp take_html([line | rest] = lines, nil, html) do
    if blank?(line), do: {Enum.reverse(html), lines}, else: take_html(rest, nil, [line | html])
  end

  defp take_html([line | rest], ending, html) do
    if ending.(line),
      do: {Enum.reverse([line | html]), rest},
      else: take_html(rest, ending, [line | html])
  end

  defp take_html([], _ending, html), do: {Enum.reverse(html), []}

  defp table([head, delimiter | lines]) do
    head = split_row(head)
    aligns = Enum.map(split_row(delimiter), &alignment/1)
    {rows, rest} = Enum.split_while(lines, &(not blank?(&1) and not starts_block?(&1)))
    width = length(head)
    padding = List.duplicate("", width)
    rows = Enum.map(rows, &(&1 |> split_row() |> Enum.concat(padding) |> Enum.take(width)))
    {{:table, aligns, head, rows}, rest}
  end

  defp alignment(cell) do
    case {String.starts_with?(cell, ":"), String.ends_with?(cell, ":")} do
      {true, true} -> "center"
      {_, true} -> "right"
      {true, _} -> "left"
      _ -> nil
    end
  end

  defp note_lines([line | rest] = lines, body) do
    cond do
      blank?(line) -> note_lines(rest, ["" | body])
      indent(line) >= 4 -> note_lines(rest, [drop_chars(line, 4) | body])
      lazy?(body, line) -> note_lines(rest, [line | body])
      true -> {trim_note(body), lines}
    end
  end

  defp note_lines([], body), do: {trim_note(body), []}

  # A lazy continuation line: it continues the last paragraph of a footnote
  # without being indented.
  defp lazy?(body, line), do: hd(body) != "" and not starts_block?(line) and notedef(line) == nil

  defp trim_note(body), do: body |> Enum.drop_while(&(&1 == "")) |> Enum.reverse()

  # s without its first n characters.
  defp drop_chars(s, 0), do: s
  defp drop_chars(<<_::utf8, rest::binary>>, n), do: drop_chars(rest, n - 1)
  defp drop_chars(_s, _n), do: ""

  # s without at most n leading spaces.
  defp unindent(" " <> rest, n) when n > 0, do: unindent(rest, n - 1)
  defp unindent(s, _n), do: s

  # Rendering

  defp render(md, nodes, tight \\ false) do
    {parts, md} = Enum.map_reduce(nodes, md, fn node, md -> render_node(md, node, tight) end)
    {Enum.join(parts, "\n"), md}
  end

  defp render_node(md, {:p, text}, tight) do
    {html, md} = inline(md, text)

    cond do
      tight -> {html, md}
      figure = figure(html) -> {figure, md}
      true -> {"<p>#{html}</p>", md}
    end
  end

  defp render_node(md, {:h, level, text}, _tight) do
    level = min(6, level + md.shift)
    {html, md} = inline(md, text)
    {id, md} = new_id(md, plain(html))
    md =
      if md.headings,
        do: %{md | headings: [{level, id, squeeze(plain(html))} | md.headings]},
        else: md

    {~s(<h#{level} id="#{id}">#{html}</h#{level}>), md}
  end

  defp render_node(md, {:code, lang, code}, _tight) do
    class = if lang == "", do: "", else: ~s( class="language-#{esc_attr(lang)}")
    {"<pre><code#{class}>#{esc(code)}</code></pre>", md}
  end

  defp render_node(md, :hr, _tight), do: {"<hr>", md}

  defp render_node(md, {:quote, children}, _tight) do
    {html, md} = render(md, children)
    {"<blockquote>\n#{html}\n</blockquote>", md}
  end

  defp render_node(md, {:list, ordered, start, loose, items}, _tight) do
    tag = if ordered, do: "ol", else: "ul"
    attr = if ordered and start != 1, do: ~s( start="#{start}"), else: ""

    {items, md} =
      Enum.map_reduce(items, md, fn children, md ->
        {box, children} = task_box(children)
        {body, md} = render(md, children, not loose)

        body =
          cond do
            box == "" -> body
            loose -> String.replace(body, "<p>", "<p>" <> box, global: false)
            true -> box <> body
          end

        {if(loose, do: "<li>\n#{body}\n</li>", else: "<li>#{body}</li>"), md}
      end)

    {"<#{tag}#{attr}>\n#{Enum.join(items, "\n")}\n</#{tag}>", md}
  end

  defp render_node(md, {:html, html}, _tight), do: {html, md}

  defp render_node(md, {:table, aligns, head, rows}, _tight) do
    {head, md} = table_row(md, head, aligns, "th")
    {rows, md} = Enum.map_reduce(rows, md, &table_row(&2, &1, aligns, "td"))
    body = if rows == [], do: [], else: ["<tbody>" | rows] ++ ["</tbody>"]
    lines =
      [~s(<div class="wide">), "<table>", "<thead>", head, "</thead>"] ++
        body ++ ["</table>", "</div>"]

    {Enum.join(lines, "\n"), md}
  end

  defp table_row(md, cells, aligns, tag) do
    {cells, md} =
      cells
      |> Enum.zip(aligns)
      |> Enum.map_reduce(md, fn {cell, align}, md ->
        style = if align, do: ~s( style="text-align: #{align}"), else: ""
        {html, md} = inline(md, cell)
        {"<#{tag}#{style}>#{html}</#{tag}>", md}
      end)

    {"<tr>#{Enum.join(cells)}</tr>", md}
  end

  defp task_box([{:p, text} | rest] = children) do
    case Regex.run(~r/^\[([ xX])\][ \t]+/, text) do
      [mark, check] ->
        checked = if check == " ", do: "", else: " checked"
        text = binary_part(text, byte_size(mark), byte_size(text) - byte_size(mark))
        {~s(<input type="checkbox" disabled#{checked}> ), [{:p, text} | rest]}

      nil ->
        {"", children}
    end
  end

  defp task_box(children), do: {"", children}

  defp render_notes(md, k, items) do
    case Enum.at(md.note_order, k - 1) do
      nil ->
        items = items |> Enum.reverse() |> Enum.join("\n")
        {~s(<section class="footnotes">\n<ol>\n#{items}\n</ol>\n</section>), md}

      label ->
        {children, _gap, md} = parse(md, Map.fetch!(md.notes, label))
        {body, md} = render(md, children)
        back = ~s( <a href="#fnref:#{k}" class="back" aria-label="Back to the text">&#8617;</a>)

        body =
          if String.ends_with?(body, "</p>"),
            do: binary_part(body, 0, byte_size(body) - 4) <> back <> "</p>",
            else: body <> back

        render_notes(md, k + 1, [~s(<li id="fn:#{k}">#{body}</li>) | items])
    end
  end

  # An image that is alone in its paragraph becomes a <figure>. Its title, if
  # there is one, becomes the caption, and the picture links to the full-size
  # file unless the author already put it inside a link.
  defp figure(html) do
    with [_, open, img | rest] <- Regex.run(~r/^(<a\b[^>]*>)?(<img\b[^>]*>)(<\/a>)?$/, String.trim(html)),
         close = Enum.at(rest, 0, ""),
         true <- (open == "") == (close == "") do
      {img, caption} = caption(img)
      picture = if open != "", do: open <> img <> close, else: full_size_link(img)

      if caption == "",
        do: "<figure>\n#{picture}\n</figure>",
        else: "<figure>\n#{picture}\n<figcaption>#{caption}</figcaption>\n</figure>"
    else
      _ -> nil
    end
  end

  defp caption(img) do
    case Regex.run(~r/\stitle="([^"]*)"/u, img, return: :index) do
      [{at, size}, {from, title_size}] ->
        rest = binary_part(img, at + size, byte_size(img) - at - size)
        {binary_part(img, 0, at) <> rest, img |> binary_part(from, title_size) |> String.trim()}

      nil ->
        {img, ""}
    end
  end

  defp full_size_link(img) do
    case Regex.run(~r/\ssrc="([^"]*)"/u, img) do
      [_, src] ->
        if String.starts_with?(String.downcase(src), "data:"),
          do: img,
          else: ~s(<a class="full" href="#{src}">#{img}</a>)

      nil ->
        img
    end
  end

  defp new_id(md, text) do
    base = ~r/[^\p{L}\p{N}_\- ]/u |> Regex.replace(casefold(text), "") |> String.trim()

    base =
      case Regex.replace(~r/[\s-]+/u, base, "-") do
        "" -> "section"
        base -> base
      end

    id =
      if MapSet.member?(md.ids, base) do
        Stream.iterate(2, &(&1 + 1))
        |> Stream.map(fn k -> "#{base}-#{k}" end)
        |> Enum.find(&(not MapSet.member?(md.ids, &1)))
      else
        base
      end

    {id, %{md | ids: MapSet.put(md.ids, id)}}
  end

  # Inline content. The scanner moves through the text by byte offset and
  # keeps the nodes made so far (newest first: HTML strings and Delim runs),
  # the open brackets, the plain text not yet emitted and whether it is
  # inside a raw <a> tag.
  @doc """
  Converts inline Markdown, such as the text of a paragraph or a heading,
  and returns `{html, converter}`.
  """
  def inline(md, text) do
    scan(md, text, 0, %{nodes: [], count: 0, brackets: [], buf: [], anchor: false})
  end

  defp scan(md, text, i, st) when i >= byte_size(text) do
    {emphasis([], Enum.reverse(flush(st).nodes)), md}
  end

  defp scan(md, text, i, st) do
    rest = from(text, i)

    case token(md, text, i, rest, st) do
      {md, i, st} ->
        scan(md, text, i, st)

      nil ->
        size = char_size(rest)
        scan(md, text, i + size, %{st | buf: [binary_part(rest, 0, size) | st.buf]})
    end
  end

  # The inline element that starts at offset i, or nil for a plain character.
  defp token(md, text, i, rest, st) do
    case rest do
      <<"\\", c, _::binary>> when c in @escapable ->
        {md, i + 2, %{st | buf: [<<c>> | st.buf]}}

      <<"\\\n", _::binary>> ->
        {md, i + 2, push(flush(st), "<br>\n")}

      <<"`", _::binary>> ->
        {i, st} = code_span(text, i, st)
        {md, i, st}

      <<"<", _::binary>> ->
        autolink(md, text, i, st) || raw_html(md, text, i, st)

      <<"&", _::binary>> ->
        entity(md, text, i, st)

      <<"![", _::binary>> ->
        {md, i + 2, open_bracket(st, "![", true, i + 2)}

      <<"[", _::binary>> ->
        wikilink(md, text, i, st) || note_ref(md, text, i, st) ||
          {md, i + 1, open_bracket(st, "[", false, i + 1)}

      <<"]", _::binary>> ->
        if st.brackets != [], do: close_bracket(md, text, i, st)

      <<c, _::binary>> when c in ~c"*_~" ->
        {i, st} = delimiter_run(text, i, c, st)
        {md, i, st}

      <<"\n", _::binary>> ->
        {md, i + 1, line_break(st)}

      <<"h", _::binary>> ->
        bare_url(md, text, i, st)

      _ ->
        nil
    end
  end

  defp flush(%{buf: []} = st), do: st
  defp flush(st) do
    text = st.buf |> Enum.reverse() |> IO.iodata_to_binary()
    push(%{st | buf: []}, esc(text))
  end

  defp push(st, node), do: %{st | nodes: [node | st.nodes], count: st.count + 1}

  defp open_bracket(st, node, image, label_at) do
    st = push(flush(st), node)
    bracket = %{at: st.count - 1, image: image, label_at: label_at, active: true}
    %{st | brackets: [bracket | st.brackets]}
  end

  # HTML does not allow a link inside another link, so once a link is
  # complete, the brackets still open before it can only be literal text.
  # Image brackets stay active.
  defp deactivate(brackets) do
    Enum.map(brackets, fn
      %{image: true} = bracket -> bracket
      bracket -> %{bracket | active: false}
    end)
  end

  defp line_break(st) do
    pending = st.buf |> Enum.reverse() |> IO.iodata_to_binary()
    kept = String.trim_trailing(pending, " ")
    hard = byte_size(pending) - byte_size(kept) >= 2
    push(flush(%{st | buf: [kept]}), if(hard, do: "<br>\n", else: "\n"))
  end

  defp code_span(text, i, st) do
    j = skip(text, i, ?`)

    case closing_ticks(text, j, j - i) do
      {start, stop} ->
        code = text |> binary_part(j, start - j) |> String.replace("\n", " ")

        # One space is removed from each end, unless the code span consists only of
        # spaces.
        padded = String.starts_with?(code, " ") and String.ends_with?(code, " ")
        code =
          if padded and String.trim(code) != "",
            do: binary_part(code, 1, byte_size(code) - 2),
            else: code

        {stop, push(flush(st), "<code>#{esc(code)}</code>")}

      nil ->
        {j, %{st | buf: [binary_part(text, i, j - i) | st.buf]}}
    end
  end

  # {start, stop} of the first run of exactly n backticks at or after offset i.
  defp closing_ticks(text, i, n) do
    case :binary.match(text, "`", scope: {i, byte_size(text) - i}) do
      {start, 1} ->
        stop = skip(text, start, ?`)
        if stop - start == n, do: {start, stop}, else: closing_ticks(text, stop, n)

      :nomatch ->
        nil
    end
  end

  # Offset just past the run of the byte char that starts at i.
  defp skip(text, i, char) do
    case from(text, i) do
      <<c, _::binary>> when c == char -> skip(text, i + 1, char)
      _ -> i
    end
  end

  defp autolink(md, text, i, st) do
    case Regex.run(
           ~r"\G<([A-Za-z][A-Za-z0-9+.-]{1,31}:[^\s<>]*|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*)>"u,
           text,
           offset: i
         ) do
      [whole, url] ->
        href = if String.contains?(url, ":"), do: url, else: "mailto:" <> url
        html = ~s(<a href="#{esc_attr(href(md, href))}">#{esc(url)}</a>)
        {md, i + byte_size(whole), push(flush(st), html)}

      nil ->
        nil
    end
  end

  defp raw_html(md, text, i, st) do
    case Regex.run(
           ~r/\G<(?:[A-Za-z][A-Za-z0-9-]*(?:\s+[A-Za-z_:][A-Za-z0-9_.:-]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*\/?|\/[A-Za-z][A-Za-z0-9-]*\s*|!--[\s\S]*?--)>/u,
           text,
           offset: i
         ) do
      [tag] ->
        lower = String.downcase(tag)

        anchor =
          cond do
            Regex.match?(~r/^<a[\s>]/u, lower) -> true
            String.starts_with?(lower, "</a") -> false
            true -> st.anchor
          end

        {md, i + byte_size(tag), push(flush(%{st | anchor: anchor}), tag)}

      nil ->
        nil
    end
  end

  defp entity(md, text, i, st) do
    case Regex.run(~r/\G&(?:#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});/, text, offset: i) do
      [ref] -> {md, i + byte_size(ref), push(flush(st), ref)}
      nil -> nil
    end
  end

  defp wikilink(md, text, i, st) do
    with [whole, raw] <- Regex.run(~r/\G\[\[([^\[\]\n]+)\]\]/u, text, offset: i),
         {target, _shown} = partition(raw, "|"),
         true <- Regex.match?(~r/[^ \t#]/, target) do
      {html, md} = wiki_anchor(md, raw)
      st = push(flush(st), html)
      {md, i + byte_size(whole), %{st | brackets: deactivate(st.brackets)}}
    else
      _ -> nil
    end
  end

  # Accepted forms: [[name]], [[name|shown text]], [[name#heading]] and
  # [[#heading]]. Without shown text, the link text is the target as typed,
  # minus folders and .md, with "›" in place of "#".
  defp wiki_anchor(md, raw) do
    raw = unescape_md(raw)
    {target, shown} = partition(raw, "|")
    {target, fragment} = partition(target, "#")
    {target, fragment, shown} = {String.trim(target), String.trim(fragment), String.trim(shown)}

    shown =
      if shown == "" do
        {_folder, name} = target |> String.trim_trailing("/") |> rpartition("/")
        name = drop_md_extension(name)

        cond do
          name != "" and fragment != "" -> "#{name} › #{fragment}"
          name != "" -> name
          true -> fragment
        end
      else
        shown
      end

    n = map_size(md.wikilinks)
    md = %{md | wikilinks: Map.put(md.wikilinks, n, {raw, target, fragment})}
    {~s(<a href="#{@wiki_mark}#{n}#{@wiki_mark}">#{esc(shown)}</a>), md}
  end

  defp note_ref(md, text, i, st) do
    with [whole, label] <- Regex.run(~r/\G\[\^([^\]\s]+)\]/u, text, offset: i),
         true <- Map.has_key?(md.notes, label) do
      {k, first, md} =
        case Enum.find_index(md.note_order, &(&1 == label)) do
          nil -> {length(md.note_order) + 1, true, %{md | note_order: md.note_order ++ [label]}}
          k -> {k + 1, false, md}
        end

      anchor = if first, do: ~s( id="fnref:#{k}"), else: ""
      {md, i + byte_size(whole), push(flush(st), ~s(<sup><a href="#fn:#{k}"#{anchor}>#{k}</a></sup>))}
    else
      _ -> nil
    end
  end

  defp close_bracket(md, text, i, %{brackets: [opener | brackets]} = st) do
    label = binary_part(text, opener.label_at, i - opener.label_at)
    hit = if opener.active, do: link_tail(md, text, i + 1, label, opener.image)

    case hit do
      {url, title, stop} ->
        st = flush(%{st | brackets: brackets})
        {inside, [_opener | before]} = Enum.split(st.nodes, st.count - opener.at - 1)
        inner = emphasis([], Enum.reverse(inside))

        {tag, md, brackets} =
          if opener.image do
            {tag, md} = image(md, url, plain(inner), title)
            {tag, md, brackets}
          else
            link = ~s(<a href="#{esc_attr(href(md, url))}"#{title_attr(title)}>#{inner}</a>)
            {link, md, deactivate(brackets)}
          end

        {md, stop, %{st | nodes: [tag | before], count: opener.at + 1, brackets: brackets}}

      nil ->
        {md, i + 1, %{st | brackets: brackets, buf: ["]" | st.buf]}}
    end
  end

  defp title_attr(title) when title in [nil, ""], do: ""
  defp title_attr(title), do: ~s( title="#{esc_attr(title)}")

  defp image(md, url, alt, title) do
    attrs =
      [
        ~s(src="#{esc_attr(href(md, url, true))}"),
        ~s(alt="#{esc_attr(alt)}"),
        if(title not in [nil, ""], do: ~s(title="#{esc_attr(title)}")),
        case md.find_image.(url) do
          {w, h} -> ~s(width="#{w}" height="#{h}")
          nil -> nil
        end,
        if(md.images > 0, do: ~s(loading="lazy"))
      ]

    {"<img #{attrs |> Enum.reject(&is_nil/1) |> Enum.join(" ")}>", %{md | images: md.images + 1}}
  end

  defp href(md, url, image \\ false) do
    url = if image, do: url, else: md.fix_href.(url)
    url_encode(url, "/:#?&=+%@!$'()*,;~[]")
  end

  defp delimiter_run(text, i, c, st) do
    j = skip(text, i, c)
    prev = char_before(text, i)
    next = char_at(text, j)
    left = not space?(next) and (not punct?(next) or space?(prev) or punct?(prev))
    right = not space?(prev) and (not punct?(prev) or space?(next) or punct?(next))

    {open, close} =
      if c == ?_,
        do: {left and (not right or punct?(prev)), right and (not left or punct?(next))},
        else: {left, right}

    if c == ?~ and j - i > 2 do
      {j, %{st | buf: [binary_part(text, i, j - i) | st.buf]}}
    else
      {j, push(flush(st), %Delim{ch: <<c>>, n: j - i, orig: j - i, open: open, close: close})}
    end
  end

  defp punct?(char) when char < 128, do: char in @escapable
  defp punct?(char), do: Regex.match?(~r/^[\p{P}\p{S}]$/u, <<char::utf8>>)

  # The text from byte offset i to the end ("" past the end).
  defp from(text, i) when i <= byte_size(text), do: binary_part(text, i, byte_size(text) - i)
  defp from(_text, _i), do: ""

  # The character at byte offset i, or a space past the end, because the
  # edges of the text count as whitespace for emphasis.
  defp char_at(text, i) do
    case from(text, i) do
      <<c::utf8, _::binary>> -> c
      _ -> ?\s
    end
  end

  # The character before byte offset i, or a space at the start.
  defp char_before(_text, 0), do: ?\s
  defp char_before(text, i), do: char_start(text, i - 1)

  defp char_start(text, k) do
    case from(text, k) do
      <<0b10::2, _::bitstring>> when k > 0 -> char_start(text, k - 1)
      _ -> char_at(text, k)
    end
  end

  defp char_size(<<c::utf8, _::binary>>), do: utf8_size(c)
  defp char_size(_rest), do: 1

  defp utf8_size(c) when c < 0x80, do: 1
  defp utf8_size(c) when c < 0x800, do: 2
  defp utf8_size(c) when c < 0x10000, do: 3
  defp utf8_size(_c), do: 4

  defp bare_url(md, text, i, st) do
    prev = char_before(text, i)

    with true <- st.brackets == [] and not st.anchor and (space?(prev) or prev in ~c"(*_~\"'"),
         [found] <- Regex.run(~r"\Ghttps?://[^\s<>]+"u, text, offset: i),
         url = trim_url(found),
         {_scheme, host} = partition(url, "//"),
         true <- String.contains?(host, ".") do
      {md, i + byte_size(url), push(flush(st), ~s(<a href="#{esc_attr(href(md, url))}">#{esc(url)}</a>))}
    else
      _ -> nil
    end
  end

  # Punctuation at the end of a bare address belongs to the sentence, and so
  # does a ")" without a matching "(" inside the address, as in
  # "(see https://example.org)".
  defp trim_url(""), do: ""

  defp trim_url(url) do
    last = :binary.last(url)
    unclosed = last == ?) and occurrences(url, ")") > occurrences(url, "(")

    if last in ~c".,:;!?*_~'\"" or unclosed,
      do: trim_url(binary_part(url, 0, byte_size(url) - 1)),
      else: url
  end

  defp occurrences(s, sub), do: length(:binary.matches(s, sub))

  # Emphasis: matches the delimiter runs in pairs. The nodes are walked as a
  # zipper, with `seen` holding those already passed (nearest first), and each
  # closing run is matched with the nearest earlier run that can open.
  defp emphasis(seen, []), do: seen |> Enum.reverse() |> Enum.map_join(&literal/1)

  defp emphasis(seen, [%Delim{close: true, n: n} = closer | rest]) when n > 0 do
    case find_opener(seen, closer, []) do
      nil ->
        emphasis([closer | seen], rest)

      {inside, opener, before} ->
        {use, tag} =
          cond do
            closer.ch == "~" -> {closer.n, "del"}
            opener.n >= 2 and closer.n >= 2 -> {2, "strong"}
            true -> {1, "em"}
          end

        html = "<#{tag}>#{Enum.map_join(inside, &literal/1)}</#{tag}>"
        opener = %{opener | n: opener.n - use}
        closer = %{closer | n: closer.n - use}
        seen = if opener.n > 0, do: [html, opener | before], else: [html | before]
        emphasis(seen, if(closer.n > 0, do: [closer | rest], else: rest))
    end
  end

  defp emphasis(seen, [node | rest]), do: emphasis([node | seen], rest)

  # {nodes between, opener, nodes before the opener}, or nil.
  defp find_opener([], _closer, _inside), do: nil

  defp find_opener([%Delim{} = d | before], closer, inside) do
    if pairs?(d, closer), do: {inside, d, before}, else: find_opener(before, closer, [d | inside])
  end

  defp find_opener([node | before], closer, inside),
    do: find_opener(before, closer, [node | inside])

  defp pairs?(%Delim{ch: ch, open: true, n: n} = d, %Delim{ch: ch} = closer) when n > 0 do
    if ch == "~", do: n == closer.n, else: not rule_of_three?(d, closer)
  end

  defp pairs?(_d, _closer), do: false

  # CommonMark's "multiple of 3" rule: if one of the two runs can both open
  # and close, the sum of their original lengths must not be a multiple of 3
  # unless both lengths are.
  defp rule_of_three?(d, closer) do
    (d.close or closer.open) and rem(d.orig + closer.orig, 3) == 0 and
      (rem(d.orig, 3) != 0 or rem(closer.orig, 3) != 0)
  end

  defp literal(%Delim{ch: ch, n: n}), do: String.duplicate(ch, n)
  defp literal(html), do: html

  # Links

  # {url, title, stop} of the link whose text ends just before offset i, or
  # nil.
  defp link_tail(md, text, i, label, image) do
    case from(text, i) do
      <<"(", _::binary>> ->
        inline_link(text, i) || (image && loose_image(text, i)) || shortcut(md, label, i)

      <<"[", _::binary>> ->
        full_reference(md, text, i, label)

      _ ->
        shortcut(md, label, i)
    end
  end

  defp inline_link(text, i) do
    with {dest, j} <- destination(text, skip_spaces(text, i + 1)),
         {title, k} = link_title(text, j, skip_spaces(text, j)),
         <<")", _::binary>> <- from(text, k) do
      {unescape_md(dest), if(title in [nil, ""], do: nil, else: unescape_md(title)), k + 1}
    else
      _ -> nil
    end
  end

  defp skip_spaces(text, j) do
    case from(text, j) do
      <<c::utf8, _::binary>> ->
        if space?(c), do: skip_spaces(text, j + utf8_size(c)), else: j

      _ ->
        j
    end
  end

  # {destination, offset after it}, for a destination in angle brackets or a
  # bare one.
  defp destination(text, j) do
    case from(text, j) do
      <<"<", _::binary>> ->
        k = angle_end(text, j + 1)

        case from(text, k) do
          <<">", _::binary>> -> {binary_part(text, j + 1, k - j - 1), k + 1}
          _ -> nil
        end

      _ ->
        case bare_end(text, j, 0) do
          {k, 0} -> {binary_part(text, j, k - j), k}
          _unbalanced -> nil
        end
    end
  end

  defp angle_end(text, k) do
    case from(text, k) do
      <<c, _::binary>> when c in ~c"<>\n" -> k
      <<_, _::binary>> -> angle_end(text, after_char(text, k))
      _ -> k
    end
  end

  # {offset, open parentheses} at the end of a bare destination.
  defp bare_end(text, k, depth) do
    case from(text, k) do
      <<"\\", c, _::binary>> when c in @escapable -> bare_end(text, k + 2, depth)
      <<"(", _::binary>> -> bare_end(text, k + 1, depth + 1)
      <<")", _::binary>> when depth == 0 -> {k, 0}
      <<")", _::binary>> -> bare_end(text, k + 1, depth - 1)
      <<c::utf8, _::binary>> ->
        if space?(c) or c < 32, do: {k, depth}, else: bare_end(text, k + utf8_size(c), depth)

      _ ->
        {k, depth}
    end
  end

  # Offset after the character at k, or after both characters if k holds a
  # backslash escape.
  defp after_char(text, k) do
    case from(text, k) do
      <<"\\", c::utf8, _::binary>> -> k + 1 + utf8_size(c)
      <<c::utf8, _::binary>> -> k + utf8_size(c)
      _ -> k + 1
    end
  end

  # {title, offset after the title and the spaces that follow}. A title must
  # be separated from the destination by whitespace.
  defp link_title(text, j, k) when k > j do
    case from(text, k) do
      <<q, _::binary>> when q in ~c"\"'(" ->
        close = if q == ?(, do: ?), else: q

        case title_end(text, k + 1, close) do
          nil -> {nil, k}
          t -> {binary_part(text, k + 1, t - k - 1), skip_spaces(text, t + 1)}
        end

      _ ->
        {nil, k}
    end
  end

  defp link_title(_text, _j, k), do: {nil, k}

  defp title_end(text, t, close) do
    case from(text, t) do
      <<c, _::binary>> when c == close -> t
      <<_, _::binary>> -> title_end(text, after_char(text, t), close)
      _ -> nil
    end
  end

  defp full_reference(md, text, i, label) do
    case :binary.match(text, "]", scope: {i + 1, byte_size(text) - i - 1}) do
      {k, 1} ->
        ref =
          case binary_part(text, i + 1, k - i - 1) do
            "" -> label
            ref -> ref
          end

        case Map.get(md.refs, label_key(ref)) do
          {url, title} -> {url, title, k + 1}
          nil -> nil
        end

      :nomatch ->
        shortcut(md, label, i)
    end
  end

  defp shortcut(md, label, i) do
    case Map.get(md.refs, label_key(label)) do
      {url, title} -> {url, title, i}
      nil -> nil
    end
  end

  # CommonMark requires <...> around a destination with spaces, but file names
  # such as "Screenshot 2026-11-07 at 10.00.00.png" are common, so an image
  # destination may contain bare spaces. It extends to the matching ")",
  # minus an optional quoted title at the end.
  defp loose_image(text, i) do
    with k when k != nil <- loose_end(text, i + 1, 0),
         {dest, title} = text |> binary_part(i + 1, k - i - 1) |> String.trim() |> split_title(),
         dest = strip_angles(dest),
         true <- dest != "" do
      {unescape_md(dest), if(title in [nil, ""], do: nil, else: unescape_md(title)), k + 1}
    else
      _ -> nil
    end
  end

  defp loose_end(text, k, depth) do
    case from(text, k) do
      <<"\n", _::binary>> -> nil
      <<"\\", _::binary>> -> loose_end(text, after_char(text, k), depth)
      <<"(", _::binary>> -> loose_end(text, k + 1, depth + 1)
      <<")", _::binary>> when depth == 0 -> k
      <<")", _::binary>> -> loose_end(text, k + 1, depth - 1)
      <<c::utf8, _::binary>> -> loose_end(text, k + utf8_size(c), depth)
      _ -> nil
    end
  end

  defp split_title(dest) do
    case Regex.run(~r/^(.*?)\s+("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')$/su, dest) do
      [_, dest, quoted] -> {dest, binary_part(quoted, 1, byte_size(quoted) - 2)}
      nil -> {dest, nil}
    end
  end

  defp strip_angles("<" <> rest = dest) do
    if String.ends_with?(rest, ">"), do: binary_part(rest, 0, byte_size(rest) - 1), else: dest
  end

  defp strip_angles(dest), do: dest

  defp unescape_md(s), do: ~r/\\([[:punct:]])/ |> Regex.replace(s, "\\1") |> unescape_html()
end

defmodule Build.Post do
  @moduledoc """
  A single post: the converted Markdown file together with the metadata the
  other modules need (title, date, language, summary and word count).
  """
  import Build.Text
  alias Build.{Image, Markdown}

  defstruct [:rel, :dirs, :file, :stem, :out, :date, :lang, :html, :text, :body, :headings,
             :wikilinks, :description, :summary, :words, :keys]

  @doc """
  Reads the post at `rel`, a path inside the site, and converts it.

  `folders` holds the site's `:root` and the `:out` folder, from which image
  sizes are read. Returns `{:ok, post}`, or `:draft` when the front matter
  sets `draft: true`.
  """
  def read(source, rel, taken_ids, folders) do
    text = source |> File.read!() |> decode(rel) |> Build.normalize_newlines()
    {meta, body} = front_matter(text)

    if String.downcase(Map.get(meta, "draft", "")) in ["true", "yes", "1"],
      do: :draft,
      else: {:ok, convert(meta, body, rel, taken_ids, folders)}
  end

  @doc """
  Relative, URL-encoded link from the page of post `from` to the page of
  post `to`.
  """
  def href(from, to), do: to.out |> relpath(Path.dirname(from.out)) |> url_encode()

  defp convert(meta, body, rel, taken_ids, folders) do
    parts = String.split(rel, "/")
    dirs = Enum.drop(parts, -1)
    file = List.last(parts)
    stem = Path.rootname(file)

    md =
      Markdown.new(
        fix_href: &markdown_to_html/1,
        shift: 1,
        taken_ids: taken_ids,
        find_image: image_finder(rel, dirs, folders)
      )

    {heading, rest} = leading_h1(body)
    title = Map.get(meta, "title", "")

    # Title sources in order of priority: the front matter, a level-1 heading
    # at the top of the body, the file name. A leading heading that repeats
    # the front matter title is removed from the body.
    {html, body, md} =
      cond do
        title != "" ->
          {shown, md} = if heading, do: Markdown.inline(md, heading), else: {nil, md}
          body = if heading && label_key(plain(shown)) == label_key(title), do: rest, else: body
          {esc(title), body, md}

        heading ->
          {html, md} = Markdown.inline(md, heading)
          {html, rest, md}

        true ->
          {esc(title_from(stem)), body, md}
      end

    {body_html, md} = Markdown.convert(md, body)

    # The description goes into the page's <meta> tag and the summary onto the
    # home page and into the feed. Both are the front matter's description if
    # it has one; otherwise they are the start of the first paragraph, cut to
    # 160 and 320 characters.
    {description, summary} =
      case Map.get(meta, "description", "") do
        "" ->
          lead = first_paragraph(body_html)
          {shorten(lead, 160), shorten(lead, 320)}

        lead ->
          {lead, lead}
      end

    %__MODULE__{
      rel: rel,
      dirs: dirs,
      file: file,
      stem: stem,
      out: Enum.join(dirs ++ [stem <> ".html"], "/"),
      date: parse_date(meta["date"]) || parse_date(stem),
      lang: meta["lang"],
      html: html,
      text: html |> plain() |> squeeze(),
      body: body_html,
      headings: md.headings,
      wikilinks: md.wikilinks,
      description: description,
      summary: summary,
      words: length(Regex.scan(~r/[\p{L}\p{N}_][\p{L}\p{N}_'’-]*/u, plain(body_html)))
    }
  end

  defp decode(<<0xEF, 0xBB, 0xBF, text::binary>> = raw, rel),
    do: if(String.valid?(text), do: text, else: replace_invalid(raw, rel))

  defp decode(raw, rel), do: if(String.valid?(raw), do: raw, else: replace_invalid(raw, rel))

  defp replace_invalid(raw, rel) do
    Build.warn("#{rel} is not UTF-8; odd characters were replaced")
    String.replace_invalid(raw)
  end

  defp front_matter(text) do
    case Regex.run(~r/\A---[ \t]*\n(.*?\n)?(?:---|\.\.\.)[ \t]*(?:\n|\z)/s, text) do
      nil ->
        {%{}, text}

      [whole | block] ->
        meta =
          block
          |> Enum.join()
          |> String.split(~r/[\n\v\f\x{1c}-\x{1e}\x{85}\x{2028}\x{2029}]/u)
          |> Enum.reduce(%{}, &meta_line/2)

        {meta, binary_part(text, byte_size(whole), byte_size(text) - byte_size(whole))}
    end
  end

  # Parses one "key: value" line of the front matter. Indented lines and lines
  # starting with # are ignored.
  defp meta_line(line, meta) do
    with [key, value] <- String.split(line, ":", parts: 2),
         key = String.trim(key),
         true <- key != "" and not String.starts_with?(line, "#") and not indented?(line) do
      Map.put(meta, String.downcase(key), strip_quotes(String.trim(value)))
    else
      _ -> meta
    end
  end

  defp indented?(<<c::utf8, _::binary>>), do: space?(c)
  defp indented?(_line), do: false

  defp strip_quotes(<<q, _::binary>> = value) when q in ~c"'\"" and byte_size(value) > 1 do
    if :binary.last(value) == q, do: binary_part(value, 1, byte_size(value) - 2), else: value
  end

  defp strip_quotes(value), do: value

  defp parse_date(nil), do: nil

  defp parse_date(s) do
    with [_, y, m, d] <- Regex.run(~r/^\s*([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})/u, s),
         [y, m, d] = Enum.map([y, m, d], &String.to_integer/1),
         {:ok, date} <- Date.new(y, m, d),
         true <- date.year >= 1 do
      date
    else
      _ -> nil
    end
  end

  # A level-1 heading at the very top of the body, as {text, rest of the body}.
  defp leading_h1(body) do
    case body |> String.split("\n") |> Enum.drop_while(&(String.trim(&1) == "")) do
      [line | rest] ->
        case Markdown.atx(Markdown.expand_tabs(line)) do
          {1, text} when text != "" -> {text, Enum.join(rest, "\n")}
          _ -> setext_h1(line, rest, body)
        end

      [] ->
        {nil, body}
    end
  end

  defp setext_h1(line, [underline | rest], body) do
    if Markdown.indent(line) < 4 and Regex.match?(~r/^ {0,3}=+[ \t]*$/, underline),
      do: {String.trim(line), Enum.join(rest, "\n")},
      else: {nil, body}
  end

  defp setext_h1(_line, [], body), do: {nil, body}

  defp title_from(stem) do
    name =
      case Regex.replace(~r/^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}[-_ ]*/, stem, "") do
        "" -> stem
        name -> name
      end

    case ~r/[-_\s]+/u |> Regex.split(name) |> Enum.join(" ") |> String.trim() do
      <<c::utf8, rest::binary>> -> String.upcase(<<c::utf8>>) <> rest
      "" -> ""
    end
  end

  defp first_paragraph(html) do
    ~r/<p>(.*?)<\/p>/s
    |> Regex.scan(html, capture: :all_but_first)
    |> Enum.find_value("", fn [para] ->
      lead = para |> String.replace(~r/<sup><a href="#fn:\d+"[^>]*>\d+<\/a><\/sup>/, "") |> plain() |> squeeze()
      if lead != "", do: lead
    end)
  end

  # Shortens text to at most limit characters, cutting at a space and adding
  # "…".
  defp shorten(text, limit) do
    chars = String.codepoints(text)

    if length(chars) <= limit do
      text
    else
      cut = chars |> Enum.take(limit - 3) |> Enum.join()
      {head, _tail} = rpartition(cut, " ")
      head = if String.contains?(cut, " "), do: head, else: cut
      String.replace(head, ~r/[,;:.]+\z/, "") <> "…"
    end
  end

  # Links to other Markdown files are rewritten to point at the generated
  # pages.
  defp markdown_to_html(url) do
    if Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/|#)/, url) do
      url
    else
      [path | fragment] = String.split(url, "#", parts: 2)
      [path | query] = String.split(path, "?", parts: 2)
      path = Regex.replace(~r/\.(?:md|markdown)\z/i, path, ".html")
      path <> Enum.map_join(query, &("?" <> &1)) <> Enum.map_join(fragment, &("#" <> &1))
    end
  end

  # Returns a function from an image address in the post to the picture's
  # {width, height}, or nil for remote images and unknown formats. A local
  # image that is missing from the published output produces a warning,
  # because it would appear as a broken picture.
  defp image_finder(rel, dirs, %{root: root, out: out}) do
    here = Enum.join(dirs, "/")

    fn url ->
      cond do
        Regex.match?(~r/^(?:[A-Za-z]:[\\\/]|file:)/i, url) ->
          Build.warn(
            "#{rel}: image #{url} points at a file on your computer, not in the site folder"
          )
          nil

        Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/\/)/, url) ->
          nil

        true ->
          {path, _fragment} = partition(url, "#")
          {path, _query} = partition(path, "?")
          local_image(rel, here, url_decode(path), url, root, out)
      end
    end
  end

  defp local_image(_rel, _here, "", _url, _root, _out), do: nil

  defp local_image(rel, here, path, url, root, out) do
    file =
      cond do
        String.starts_with?(path, "/") -> String.trim_leading(path, "/")
        here == "" -> path
        true -> here <> "/" <> path
      end
      |> normpath()

    cond do
      file == ".." or String.starts_with?(file, "../") ->
        Build.warn("#{rel}: image #{url} is outside the site folder")
        nil

      File.regular?(Path.join(out, file)) ->
        Image.size(Path.join(out, file))

      File.regular?(Path.join(root, file)) ->
        Build.warn("#{rel}: image #{url} is in a folder that is not published")
        nil

      true ->
        Build.warn("#{rel}: image #{url} not found")
        nil
    end
  end

  defp relpath(target, base) do
    {target, base} = drop_common(segments(target), segments(base))

    case List.duplicate("..", length(base)) ++ target do
      [] -> "."
      parts -> Enum.join(parts, "/")
    end
  end

  defp segments(path), do: path |> String.split("/") |> Enum.reject(&(&1 in ["", "."]))

  defp drop_common([part | target], [part | base]), do: drop_common(target, base)
  defp drop_common(target, base), do: {target, base}
end

defmodule Build.Folder do
  @moduledoc """
  The folders that contain the posts, as a tree. The archive on the home
  page is rendered from it.
  """
  import Build.Text

  defstruct name: "", path: "", folders: %{}, posts: []

  def new, do: %__MODULE__{}

  def add(folder, [], post), do: %{folder | posts: folder.posts ++ [post]}

  def add(folder, [part | parts], post) do
    path = if folder.path == "", do: part, else: folder.path <> "/" <> part
    sub = Map.get(folder.folders, part, %__MODULE__{name: part, path: path})
    %{folder | folders: Map.put(folder.folders, part, add(sub, parts, post))}
  end

  # Natural order, with the plain name as tie-breaker.
  def sorted_folders(folder) do
    folder.folders |> Map.values() |> Enum.sort_by(&{natural(&1.name), &1.name})
  end

  # Newest first. Posts without a date follow, sorted by title.
  def sorted_posts(folder) do
    {dated, undated} = Enum.split_with(folder.posts, & &1.date)
    dated = dated |> Enum.sort_by(&{Date.to_erl(&1.date), natural(&1.text)}) |> Enum.reverse()
    dated ++ Enum.sort_by(undated, &natural(&1.text))
  end

  @doc """
  Returns every post in the tree, with the posts of the subfolders before
  the folder's own posts.
  """
  def walk(folder), do: Enum.flat_map(sorted_folders(folder), &walk/1) ++ sorted_posts(folder)

  @doc "Number of posts in the folder and all its subfolders."
  def count(folder) do
    length(folder.posts) + (folder.folders |> Map.values() |> Enum.map(&count/1) |> Enum.sum())
  end

  @doc "Number of folders below this one, at any depth."
  def subfolders(folder) do
    folder.folders |> Map.values() |> Enum.map(&(1 + subfolders(&1))) |> Enum.sum()
  end

  @doc """
  Anchor id of a folder's entry in the archive: its path with whitespace
  replaced by dashes, plus a trailing slash.
  """
  def id(parts), do: Regex.replace(~r/\s+/u, Enum.join(parts, "/"), "-") <> "/"
end

defmodule Build.Names do
  @moduledoc """
  Resolves the targets of [[wiki links]].

  A link can name a post by its file name, with or without the date prefix,
  or by its title, and case, accents and punctuation are ignored. When two
  posts share a name, a folder path in front of it selects one
  ([[notes/zig/comptime]]), counted from the top of the site or from the
  folder of the linking post. A `#heading` suffix links to a heading of the
  target by its text.
  """
  import Build.Text
  alias Build.Post

  defstruct [:posts, :drafts]

  def new(posts, drafts) do
    posts =
      Enum.map(posts, fn post ->
        %{post | keys: {name_key(post.stem), name_key(undated(post.stem)), name_key(post.text)}}
      end)

    drafts =
      Enum.reduce(drafts, %{}, fn rel, acc ->
        stem = rel |> String.split("/") |> List.last() |> Path.rootname()
        acc |> Map.put_new(name_key(stem), rel) |> Map.put_new(name_key(undated(stem)), rel)
      end)

    %__MODULE__{posts: posts, drafts: drafts}
  end

  @doc """
  Replaces the link placeholders in a post with real links. Returns
  `{post, warnings}`, with a warning for every missing or ambiguous target.
  """
  def resolve(names, post) do
    {links, warnings} =
      [post.body, post.html]
      |> Enum.flat_map(&Regex.scan(placeholder(), &1, capture: :all_but_first))
      |> Enum.map_reduce([], fn [n, label], warnings ->
        {html, more} = link(names, post, String.to_integer(n), label)
        {{n, html}, warnings ++ more}
      end)

    links = Map.new(links)
    fill = fn html -> Regex.replace(placeholder(), html, fn _, n, _label -> links[n] end) end
    {%{post | body: fill.(post.body), html: fill.(post.html)}, Enum.uniq(warnings)}
  end

  # Build.Markdown writes each [[link]] as an <a> whose href is the number of
  # the link between two private-use characters.
  defp placeholder, do: ~r/<a href="\x{E000}(\d+)\x{E000}">(.*?)<\/a>/su

  defp link(names, here, n, label) do
    {raw, target, fragment} = Map.fetch!(here.wikilinks, n)
    {there, warnings} = if target == "", do: {here, []}, else: find(names, here, raw, target)

    if there == nil do
      {~s(<span class="missing" title="Not written yet">#{label}</span>), warnings}
    else
      same = there.rel == here.rel
      href = Post.href(here, there)

      {href, warnings} =
        if fragment == "" do
          {href, warnings}
        else
          key = name_key(fragment)

          case Enum.find(there.headings, &heading?(&1, key)) do
            {_level, id, _text} ->
              {if(same, do: "", else: href) <> "#" <> url_encode(id), warnings}

            nil ->
              {href, warnings ++ [warning(here, raw, "has no heading called #{fragment}")]}
          end
        end

      title = if same, do: "", else: ~s( title="#{esc_attr(there.text)}")
      {~s(<a href="#{esc_attr(href)}"#{title}>#{label}</a>), warnings}
    end
  end

  defp heading?({_level, id, text}, key), do: key in [name_key(text), name_key(id)]

  # Returns {post or nil, warnings}.
  defp find(names, here, raw, target) do
    {folder, name} = rpartition(target, "/")
    key = name_key(drop_md_extension(name))
    pool = if folder == "", do: names.posts, else: in_folder(names, here, folder)
    hits = if key == "", do: nil, else: Enum.find_value(0..2, &tier(pool, &1, key))

    cond do
      key == "" ->
        {nil, [warning(here, raw, "matches no post")]}

      hits != nil ->
        near = Enum.filter(hits, &(&1.dirs == here.dirs))
        near = if near == [], do: hits, else: near

        warnings =
          if length(near) > 1 do
            choices = Enum.map_join(near, " or ", & &1.rel)
            message = "could mean #{choices}; using the first, put its folder in front to pick another"
            [warning(here, raw, message)]
          else
            []
          end

        {Enum.min_by(near, &natural(&1.rel)), warnings}

      folder == "" and Map.has_key?(names.drafts, key) ->
        message = "is a draft (#{names.drafts[key]}), so it shows as not written yet"
        {nil, [warning(here, raw, message)]}

      true ->
        {nil, [warning(here, raw, "matches no post")]}
    end
  end

  # Posts whose file name (tier 0), undated file name (tier 1) or title
  # (tier 2) matches key. find/4 tries the tiers in this order.
  defp tier(pool, tier, key) do
    case Enum.filter(pool, &(elem(&1.keys, tier) == key)) do
      [] -> nil
      hits -> hits
    end
  end

  defp in_folder(names, here, folder) do
    found = posts_in(names, String.trim(folder, "/"))

    if found != [] or String.starts_with?(folder, "/"),
      do: found,
      else: posts_in(names, Enum.join(here.dirs ++ [folder], "/"))
  end

  defp posts_in(names, path) do
    path = if path == "", do: ".", else: normpath(path)

    if path == ".." or String.starts_with?(path, "../") do
      []
    else
      want = path |> String.split("/") |> Enum.reject(&(&1 == ".")) |> Enum.map(&name_key/1)
      Enum.filter(names.posts, fn post -> Enum.map(post.dirs, &name_key/1) == want end)
    end
  end

  defp warning(here, raw, message), do: "#{here.rel}: [[#{raw}]] #{message}"

  defp undated(stem), do: Regex.replace(~r/^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}[-_ ]*/, stem, "")

  # Normalised form of a name. "A Static Site", "a-static-site" and
  # "a_static_site" give the same key, and so do "İstanbul" and "istanbul".
  defp name_key(s) do
    s
    |> casefold()
    |> :unicode.characters_to_nfkd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> squeeze()
  end
end

defmodule Build.Flip do
  @moduledoc """
  Theme switching without JavaScript. Every page is written twice, once as
  itself and once as a twin in the other theme (`notes.html` and
  `notes.flip.html`). The switch in the header links each page to its twin,
  and inside a twin every link to another page of the site points to that
  page's twin, so the chosen theme stays in effect from page to page.
  """
  import Build.Text

  @suffix ".flip.html"

  def name(name), do: String.replace_suffix(name, ".html", "") <> @suffix

  @doc """
  Returns the page at `rel` and its twin as two `{path, html}` pairs.
  `pages` is the set of all page paths and decides which links are
  rewritten.
  """
  def pair(rel, html, pages) do
    [{rel, switch(html, name(Path.basename(rel)))}, {name(rel), twin(html, rel, pages)}]
  end

  @doc """
  Points the theme switch (`#lights`) at `target`, a page in the same
  folder.
  """
  def switch(html, target) do
    href = ~s( href="#{esc_attr(url_encode(target))}#lights")

    Regex.replace(
      ~r/<a\b[^>]*\bid="lights"[^>]*>/,
      html,
      fn tag -> Regex.replace(~r/\shref="[^"]*"/, tag, fn _ -> href end, global: false) end,
      global: false
    )
  end

  defp twin(html, rel, pages) do
    here = Path.dirname(rel)

    html =
      Regex.replace(~r/(\shref=")([^"]*)(")/, html, fn _, open, url, close ->
        open <> flip_url(url, here, pages) <> close
      end)

    html = switch(html, Path.basename(rel))
    html = Regex.replace(~r/<html\b[^>]*>/, html, &mark/1, global: false)
    # Search engines should index each page only once, under its own address.
    String.replace(html, "</head>", ~s(<meta name="robots" content="noindex">\n</head>), global: false)
  end

  # Links to pages of the site get the .flip.html name. External links,
  # absolute paths and links to other files stay unchanged.
  defp flip_url(url, here, pages) do
    [path | _] = String.split(url, ["?", "#"], parts: 2)
    rest = binary_part(url, byte_size(path), byte_size(url) - byte_size(path))

    if String.ends_with?(path, ".html") and
         not Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/)/, url) and
         MapSet.member?(pages, normpath(here <> "/" <> url_decode(path))),
       do: name(path) <> rest,
       else: url
  end

  # Adds the class "flip" to <html>; the stylesheet shows the other theme for
  # pages with that class.
  defp mark(tag) do
    if Regex.match?(~r/\sclass="/, tag),
      do: Regex.replace(~r/(\sclass=")/, tag, "\\1flip ", global: false),
      else: String.replace_suffix(tag, ">", ~s( class="flip">))
  end
end

defmodule Build.Layout do
  @moduledoc """
  The page template for posts, taken from index.html: the head, header,
  tabs, footer and marbles. Relative addresses in these parts are adjusted
  for posts in subfolders.
  """
  import Build.Text
  alias Build.{Folder, Post}

  defstruct [:html_tag, :head, :header, :tabs, :footer, :marbles, :name, :author, :lang, :ids]

  def new(index) do
    html_tag = pick(index, ~r/<html\b[^>]*>/sm, "<html> tag")
    [_open, head] = index |> pick(~r/<head\b[^>]*>.*?<\/head>/sm, "<head>") |> String.split(">", parts: 2)

    %__MODULE__{
      html_tag: html_tag,
      head: String.replace_suffix(head, "</head>", ""),
      header: pick(index, ~r/^[ \t]*<header\b[^>]*\bid="header".*?<\/header>/sm, ~s(<header id="header">)),
      tabs: pick(index, ~r/^[ \t]*<nav\b[^>]*\bclass="tabs".*?<\/nav>/sm, ~s(<nav class="tabs">)),
      footer: pick(index, ~r/^[ \t]*<footer\b[^>]*\bid="footer".*?<\/footer>/sm, ~s(<footer id="footer">)),
      marbles: first(Regex.run(~r/^[ \t]*<div\b[^>]*\bclass="marbles".*?<\/div>/sm, index)),
      name: ~r/<title>(.*?)<\/title>/s |> Regex.run(index) |> group() |> String.split("::") |> hd() |> String.trim(),
      author: ~r/<meta name="author" content="([^"]*)"/ |> Regex.run(index) |> group() |> String.trim(),
      lang: ~r/\slang="([^"]*)"/ |> Regex.run(html_tag) |> group(),
      # Ids already used by index.html and the post template. Headings in a post
      # must not reuse them, which is why "print" and "contents" are added here.
      ids:
        ~r/\sid="([^"]+)"/
        |> Regex.scan(index, capture: :all_but_first)
        |> List.flatten()
        |> Enum.concat(["print", "contents"])
        |> MapSet.new()
    }
  end

  defp pick(index, regex, what) do
    case Regex.run(regex, index) do
      [found | _] -> found
      nil -> Build.die("index.html has no #{what}")
    end
  end

  defp first([found | _]), do: found
  defp first(nil), do: ""

  defp group([_, group | _]), do: group
  defp group(nil), do: ""

  @doc """
  Renders the complete page of a post, with links to the previous and next
  post and a list of recent posts.
  """
  def page(layout, post, prev, next, recent) do
    root = String.duplicate("../", length(post.dirs))
    title = if layout.name != "", do: "#{layout.name} :: #{post.text}", else: post.text

    head = rebase(layout.head, root)
    head = Regex.replace(~r/<title>.*?<\/title>/s, head, fn _ -> "<title>#{esc(title)}</title>" end)

    head =
      Regex.replace(~r/(<meta name="description" content=")[^"]*(")/, head, fn _, open, close ->
        open <> esc_attr(post.description) <> close
      end)

    html_tag =
      if post.lang in [nil, ""],
        do: layout.html_tag,
        else: Regex.replace(~r/lang="[^"]*"/, layout.html_tag, fn _ -> ~s(lang="#{esc_attr(post.lang)}") end)

    blog_tab = ~s(href="#{root}index.html#blog")

    tabs =
      layout.tabs
      |> rebase(root)
      |> String.replace(~r/\s+class="on"/, "")
      |> String.replace(blog_tab, blog_tab <> ~s( class="on"), global: false)

    folders =
      post.dirs
      |> Enum.scan([], &(&2 ++ [&1]))
      |> Enum.zip(post.dirs)
      |> Enum.map(fn {path, part} ->
        ~s(<a href="#{root}index.html##{esc_attr(url_encode(Folder.id(path)))}">#{esc(part)}</a>)
      end)

    blog = ~s(<a href="#{root}index.html#blog">Blog</a>)
    crumbs = Enum.join([blog | folders] ++ [esc(post.file)], " / ")

    links =
      Enum.reject(
        [
          prev && ~s(<a class="prev" href="#{esc_attr(Post.href(post, prev))}">&laquo; #{prev.html}</a>),
          next && ~s(<a class="next" href="#{esc_attr(Post.href(post, next))}">#{next.html} &raquo;</a>)
        ],
        &is_nil/1
      )

    pager =
      if links == [],
        do: "",
        else:
          ~s(\n          <nav class="pager" aria-label="More posts">\n            ) <>
            Enum.join(links, "\n            ") <> "\n          </nav>\n"

    posted = if post.date, do: "Posted on " <> time_tag(post.date), else: ""
    source = esc_attr(url_encode(post.file))
    body = indent_html(post.body, "              ")
    toc = toc_html(post.headings, "          ")

    latest =
      case recent_items(recent, &Post.href(post, &1), post) do
        [] ->
          ""

        items ->
          Enum.join(
            [
              "",
              "          <section>",
              "            <h2>Recent posts</h2>",
              ~s(            <ul class="recent">),
              Enum.map_join(items, "\n", &("              " <> &1)),
              "            </ul>",
              "          </section>",
              ""
            ],
            "\n"
          )
      end

    header = rebase(layout.header, root)
    footer = rebase(layout.footer, root)

    """
    <!DOCTYPE html>
    #{html_tag}
    <head>#{head}</head>
    <body>

    <p class="print-note" id="print"><strong>Print preview.</strong> Press Ctrl+P/&#8984;P to print my post. <a href="#">&laquo; Back to the post</a></p>

    <div id="page">

    #{header}

      <div id="columns">

    #{tabs}

        <main id="content">

          <p class="crumbs">#{crumbs}</p>

          <div class="cols">

            <div class="primary">

              <article class="post">

                <header class="post-head">
                  <h2>#{post.html}</h2>
                  <p class="meta">#{posted}</p>
                  <ul class="tools">
                    <li><a class="print" href="#print" title="Print this post">Print</a></li>
                    <li><a class="markdown" href="#{source}" download title="Download this post as Markdown">Markdown</a></li>
                  </ul>
                </header>

                <div class="text">

    #{body}

                </div>

              </article>
    #{pager}
            </div>

            <aside class="sidebar">
    #{toc}#{latest}
            </aside>

          </div>

        </main>

      </div>

    </div>

    #{footer}

    #{layout.marbles}

    </body>
    </html>
    """
  end

  @doc """
  Returns the `<li>` lines of a recent-posts list. The entry for `here`, the
  post whose page shows the list, is set in bold and not linked.
  """
  def recent_items(recent, href, here \\ nil) do
    Enum.map(recent, fn post ->
      if here && post.rel == here.rel,
        do: ~s(<li class="here"><strong>#{esc(post.text)}</strong> #{time_tag(post.date)}</li>),
        else: ~s(<li><a href="#{esc_attr(href.(post))}">#{esc(post.text)}</a> #{time_tag(post.date)}</li>)
    end)
  end

  # Rewrites relative addresses in a part of index.html so that they work
  # from a page in a subfolder. From notes/hello.html, "style.css" becomes
  # "../style.css" and "#blog" becomes "../index.html#blog".
  defp rebase(chunk, root) do
    Regex.replace(~r/(\s(?:href|src)=")([^"]*)(")/, chunk, fn _, open, url, close ->
      url =
        cond do
          String.starts_with?(url, "#") -> root <> "index.html" <> url
          url != "" and not Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/)/, url) -> root <> url
          true -> url
        end

      open <> url <> close
    end)
  end

  # Indents every line of a fragment except those inside <pre> and
  # <textarea>, where extra spaces would change the content.
  defp indent_html(fragment, pad) do
    {lines, _raw} =
      fragment
      |> String.split("\n")
      |> Enum.map_reduce(false, fn line, raw ->
        lower = String.downcase(line)
        opened = max(rfind(lower, "<pre"), rfind(lower, "<textarea"))
        closed = max(rfind(lower, "</pre>"), rfind(lower, "</textarea>"))

        next =
          cond do
            opened > closed -> true
            closed > opened -> false
            true -> raw
          end

        {if(raw or line == "", do: line, else: pad <> line), next}
      end)

    Enum.join(lines, "\n")
  end

  defp rfind(s, sub) do
    case :binary.matches(s, sub) do
      [] -> -1
      matches -> matches |> List.last() |> elem(0)
    end
  end

  # Table of contents from the two highest heading levels of the post. It is
  # left out when it would have fewer than two entries.
  defp toc_html([], _pad), do: ""

  defp toc_html(headings, pad) do
    top = headings |> Enum.map(&elem(&1, 0)) |> Enum.min()

    items =
      headings
      |> Enum.reduce([], fn
        {level, id, text}, items when level == top or items == [] -> [{{id, text}, []} | items]
        {level, id, text}, [{entry, subs} | items] when level == top + 1 ->
          [{entry, [{id, text} | subs]} | items]

        _deeper, items -> items
      end)
      |> Enum.reverse()

    if Enum.sum(Enum.map(items, fn {_entry, subs} -> 1 + length(subs) end)) < 2 do
      ""
    else
      lines =
        [~s(<section id="contents">), "  <h2>Contents</h2>", "  <ol>"] ++
          Enum.flat_map(items, &toc_item/1) ++ ["  </ol>", "</section>"]

      "\n" <> Enum.map_join(lines, "\n", &(pad <> &1)) <> "\n"
    end
  end

  defp toc_item({entry, []}), do: ["    <li>#{toc_link(entry)}</li>"]

  defp toc_item({entry, subs}) do
    ["    <li>#{toc_link(entry)}", "      <ol>"] ++
      Enum.map(Enum.reverse(subs), fn sub -> "        <li>#{toc_link(sub)}</li>" end) ++
      ["      </ol>", "    </li>"]
  end

  defp toc_link({id, text}), do: ~s(<a href="##{esc_attr(id)}">#{esc(text)}</a>)
end

defmodule Build.Index do
  @moduledoc """
  Fills the lists on the home page: `<ul class="latest">` with the newest
  posts and their summaries, `<ul class="recent">` with their titles and
  `<ul class="tree">` with the archive.
  """
  import Build.Text
  alias Build.{Folder, Layout}

  @doc """
  Positions of the opening `<ul>` tags of the list `name`, as
  `[[{offset, length}]]`.
  """
  def slots(index, name) do
    Regex.scan(~r/<ul\b[^>]*\bclass="(?:[^"]*\s)?#{name}(?:\s[^"]*)?"[^>]*>/, index, return: :index)
  end

  @doc """
  Replaces every `<ul class="name">...</ul>` in `index` with the result of
  `make.(opening_tag, indentation)`. The opening tag is passed on as written,
  so its other attributes are kept.
  """
  def fill(index, name, make) do
    {parts, at} =
      index
      |> slots(name)
      |> Enum.reduce({[], 0}, fn [{start, size}], {parts, at} ->
        if start < at do
          {parts, at}
        else
          stop = closing_ul(index, start + size, name)
          line = index |> binary_part(0, start) |> rfind_newline()
          pad = binary_part(index, line, start - line)
          pad = if String.trim(pad) == "", do: pad, else: ""
          opening = binary_part(index, start, size)
          {[parts, binary_part(index, at, start - at), make.(opening, pad)], stop}
        end
      end)

    IO.iodata_to_binary([parts, binary_part(index, at, byte_size(index) - at)])
  end

  # Offset where the last line of s begins.
  defp rfind_newline(s) do
    case :binary.matches(s, "\n") do
      [] -> 0
      matches -> (matches |> List.last() |> elem(0)) + 1
    end
  end

  defp closing_ul(index, from, name) do
    ~r/<(\/?)ul\b[^>]*>/i
    |> Regex.scan(index, offset: from, return: :index)
    |> Enum.reduce_while(1, fn [{start, size}, {_, slash}], depth ->
      depth = if slash == 1, do: depth - 1, else: depth + 1
      if depth == 0, do: {:halt, {:stop, start + size}}, else: {:cont, depth}
    end)
    |> case do
      {:stop, stop} -> stop
      _depth -> Build.die(~s(the <ul class="#{name}"> in index.html is never closed))
    end
  end

  @doc """
  The list of newest posts on the home page. Each entry shows the title, date,
  folder and summary, followed by a "Read more" link with the word count.
  """
  def front(posts, opening, pad) do
    items =
      Enum.flat_map(posts, fn post ->
        href = esc_attr(url_encode(post.out))

        filed = if post.dirs == [], do: [], else: [filed_under(post.dirs)]

        meta = if(post.date, do: [time_tag(post.date)], else: []) ++ filed

        words = "#{thousands(post.words)} word" <> if(post.words == 1, do: "", else: "s")
        more = ~s(<a href="#{href}">Read more &raquo;</a>&nbsp;<span class="words">) <> "(#{words})</span>"
        summary = if post.summary == "", do: "", else: esc(post.summary) <> " "

        ["#{pad}  <li>", ~s(#{pad}    <h3><a href="#{href}">#{esc(post.text)}</a></h3>)] ++
          if(meta == [], do: [], else: [~s(#{pad}    <p class="meta">#{Enum.join(meta, " | ")}</p>)]) ++
          ["#{pad}    <p>#{summary}#{more}</p>", "#{pad}  </li>"]
      end)

    Enum.join([opening | items] ++ [pad <> "</ul>"], "\n")
  end

  defp filed_under(dirs) do
    id = esc_attr(url_encode(Folder.id(dirs)))
    ~s(Filed under <a href="##{id}">#{esc(Enum.join(dirs, "/"))}</a>)
  end

  def recent(posts, opening, pad) do
    items = Layout.recent_items(posts, &url_encode(&1.out))
    Enum.join([opening | Enum.map(items, &(pad <> "  " <> &1))] ++ [pad <> "</ul>"], "\n")
  end

  @doc """
  The archive: every folder with its subfolders and posts, as nested
  `<details>` elements.
  """
  def tree(top, opening, pad) do
    lines = Enum.flat_map(Folder.sorted_folders(top), &folder_lines(&1, 0, pad))
    Enum.join([opening | lines] ++ [pad <> "</ul>"], "\n")
  end

  defp folder_lines(folder, depth, pad) do
    p = pad <> "  " <> String.duplicate("      ", depth)

    posts =
      Enum.map(Folder.sorted_posts(folder), fn post ->
        posted = if post.date, do: " " <> time_tag(post.date), else: ""
        ~s(#{p}      <li class="post"><a href="#{esc_attr(url_encode(post.out))}">#{esc(post.text)}</a>#{posted}</li>)
      end)

    [
      ~s(#{p}<li id="#{esc_attr(Folder.id(String.split(folder.path, "/")))}">),
      "#{p}  <details open>",
      "#{p}    <summary>#{esc(folder.name)} <span class=\"count\">(#{Folder.count(folder)})</span></summary>",
      "#{p}    <ul>"
    ] ++
      Enum.flat_map(Folder.sorted_folders(folder), &folder_lines(&1, depth + 1, pad)) ++
      posts ++ ["#{p}    </ul>", "#{p}  </details>", "#{p}</li>"]
  end

  # 12345 -> "12,345"
  defp thousands(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end
end

defmodule Build.Feed do
  @moduledoc """
  Atom feed with the full text of the newest posts. Only dated posts are
  included, and because a post date has no time of day, every timestamp is
  midnight UTC.
  """
  import Build.Text

  def xml(layout, posts, url, feed) do
    home = String.trim_trailing(url, "/") <> "/"
    name = esc(unescape_html(layout.name))

    author =
      case esc(unescape_html(layout.author)) do
        "" -> name
        author -> author
      end

    updated =
      case posts do
        [newest | _] -> newest.date
        [] -> Date.from_erl!(elem(:calendar.local_time(), 0))
      end

    lines =
      [
        ~s(<?xml version="1.0" encoding="utf-8"?>),
        ~s(<feed xmlns="http://www.w3.org/2005/Atom"#{lang(layout.lang)}>),
        "  <title>#{name}</title>",
        ~s(  <link href="#{esc_attr(home)}"/>),
        ~s(  <link rel="self" type="application/atom+xml" href="#{esc_attr(home <> feed)}"/>),
        "  <id>#{esc(home)}</id>",
        "  <updated>#{stamp(updated)}</updated>",
        "  <author><name>#{author}</name></author>"
      ] ++ Enum.flat_map(posts, &entry(&1, home)) ++ ["</feed>"]

    # XML 1.0 does not allow these characters, and a single one would make the
    # whole feed invalid.
    Regex.replace(~r/[\x00-\x08\x0b\x0c\x0e-\x1f\x{fffe}\x{ffff}]/u, Enum.join(lines, "\n"), "") <> "\n"
  end

  defp entry(post, home) do
    url = home <> url_encode(post.out)
    summary = if post.summary == "", do: [], else: ["    <summary>#{esc(post.summary)}</summary>"]
    content = esc(absolute(post.body, url))

    [
      "  <entry#{lang(post.lang)}>",
      "    <title>#{esc(post.text)}</title>",
      ~s(    <link href="#{esc_attr(url)}"/>),
      "    <id>#{esc(url)}</id>",
      "    <updated>#{stamp(post.date)}</updated>"
    ] ++ summary ++ [~s(    <content type="html">#{content}</content>), "  </entry>"]
  end

  defp lang(code) when code in [nil, ""], do: ""
  defp lang(code), do: ~s( xml:lang="#{esc_attr(code)}")

  defp stamp(date), do: Date.to_iso8601(date) <> "T00:00:00Z"

  # A feed reader shows the post outside its page, so relative addresses in
  # the content are made absolute.
  defp absolute(fragment, base) do
    Regex.replace(~r/<[A-Za-z][^<>]*>/, fragment, fn tag ->
      Regex.replace(~r/(\s(?:href|src)=")([^"]*)(")/, tag, fn _, open, url, close ->
        open <> esc_attr(resolve(base, unescape_html(url))) <> close
      end)
    end)
  end

  # Addresses that already have a scheme (https:, mailto:) are left as they
  # are.
  defp resolve(base, ""), do: base

  defp resolve(base, url) do
    if Regex.match?(~r/^[A-Za-z][A-Za-z0-9+.-]*:/, url) do
      url
    else
      uri = URI.merge(base, url)
      URI.to_string(%{uri | query: nonempty(uri.query), fragment: nonempty(uri.fragment)})
    end
  end

  defp nonempty(""), do: nil
  defp nonempty(part), do: part
end

Build.main()
