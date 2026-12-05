defmodule Lights do
  @moduledoc """
  Pixel art for the day/night switch on the blog: a house on a hill, drawn
  at five times of day and stored as one horizontal strip of frames.

      elixir lights.exs                    # prints the --icon-lights line for style.css
      elixir lights.exs preview.png [8]    # writes an enlarged PNG of all frames

  The frames are painted from back to front in layers (sky, stars, moon,
  sun, cloud, hills, house). The SVG is drawn in the same order, so no shape
  needs holes for what lies in front of it, and the paths stay short.

  The windowlight repository has the same code split into modules.
  """

  # Frame size in pixels and the number of frames: noon, late afternoon,
  # sunset, dusk and night.
  @w 32
  @h 24
  @n 5

  # Sky colours, one list per frame, with five horizontal bands from the top
  # of the picture down.
  @sky [
    ~w(#39f #5af #7cf #9df #bef),
    ~w(#58b #89b #b9a #eb9 #fa7),
    ~w(#326 #538 #959 #e68 #f94),
    ~w(#102 #213 #325 #436 #647),
    ~w(#002 #113 #214 #315 #416)
  ]
  # First row of each band, followed by the picture height.
  @sky_edges [0, 4, 8, 11, 14, @h]

  # Colours of everything else, again one entry per frame. A nil entry leaves
  # that part out of the frame, which is how the cloud disappears at night.
  @colours %{
    back: ~w(#393 #373 #423 #213 #102),
    backtop: ~w(#5b5 #594 #634 #324 #213),
    front: ~w(#6c3 #5a3 #232 #112 #010),
    fronttop: ~w(#9e5 #8c5 #353 #223 #121),
    roof: ~w(#c33 #b33 #822 #312 #201),
    eave: ~w(#922 #822 #511 #201 #100),
    wall: ~w(#ffc #fdb #c87 #435 #224),
    shade: ~w(#cc9 #ca8 #954 #324 #113),
    glass: ~w(#39c #69c #fc3 #fc3 #fc3),
    door: ~w(#963 #853 #532 #212 #101),
    cloud: ["#fff", "#fed", "#fbc", "#647", nil],
    cloudlow: ["#cef", "#edb", "#e8a", "#436", nil]
  }

  # The sun is placed by its centre, the moon by the top-left corner of its
  # 7x7 grid. The sun sinks over the first three frames, and the moon appears
  # in the last two.
  @sun [{10, 5, "#ff6", "#fc0"}, {12, 9, "#fe5", "#f90"}, {16, 14, "#fc3", "#f60"}, nil, nil]
  @moon [nil, nil, nil, {6, 4, "#998", "#776"}, {6, 4, "#ffc", "#cc9"}]
  # Stars as {x, y, colour}. In the last frame the star at @sparkle also gets
  # a faint cross around it.
  @stars [
    [],
    [],
    [],
    [{14, 2, "#99c"}, {26, 3, "#99c"}, {2, 10, "#669"}],
    [
      {14, 2, "#fff"},
      {26, 3, "#fff"},
      {2, 10, "#ccf"},
      {19, 6, "#ccf"},
      {30, 9, "#ccf"},
      {11, 9, "#99c"},
      {23, 1, "#99c"},
      {17, 11, "#99c"}
    ]
  ]
  # Position of the twinkling star, by frame.
  @sparkle [nil, nil, nil, nil, {30, 1}]

  # Hill outlines: for each of the 32 columns, the row where the grass starts.
  # The back hill reaches down to the front hill, the front hill to the bottom
  # edge of the picture.
  @back [15, 14, 13, 13, 12, 12, 12, 12, 12, 12, 12, 13, 13, 14, 14, 15] ++
          [15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 24, 24, 24, 24, 24, 24]
  @front List.duplicate(21, 6) ++ List.duplicate(20, 5) ++ List.duplicate(19, 3) ++
           List.duplicate(18, 3) ++ List.duplicate(17, 15)

  # The house as a character grid with its top-left corner at @house_at. Its
  # last row is row 16, so it stands directly on the front hill, which starts
  # at row 17 under the house. @house_key maps each character to a colour entry.
  @house [
    ".......cc..",
    ".....r.cc..",
    "....rrrcc..",
    "...rrrrrc..",
    "..rrrrrrr..",
    ".rrrrrrrrr.",
    "eeeeeeeeeee",
    ".sssssssss.",
    ".wggwwwddw.",
    ".wggwwwddw.",
    ".wwwwwwddw."
  ]
  @house_at {19, 6}
  @house_key %{
    "r" => :roof,
    "c" => :eave,
    "e" => :eave,
    "s" => :shade,
    "w" => :wall,
    "g" => :glass,
    "d" => :door
  }

  # In the cloud, # is the lit top and o the shaded underside.
  @cloud [
    "....##....",
    "..######..",
    ".#########",
    "oooooooooo"
  ]
  @cloud_at {19, 1}

  # The sun's disc. sun/1 paints the outermost pixels in the rim colour.
  @disc [
    "..xxx..",
    ".xxxxx.",
    "xxxxxxx",
    "xxxxxxx",
    "xxxxxxx",
    ".xxxxx.",
    "..xxx.."
  ]

  # The moon: x is the lit surface and e the darker inner edge of the crescent.
  @crescent [
    "..xxx..",
    ".xxe...",
    "xxe....",
    "xxe....",
    "xxe....",
    ".xxe...",
    "..xxx.."
  ]

  def main([]), do: IO.puts("  --icon-lights: url(\"data:image/svg+xml,#{svg()}\");")
  def main([path]), do: preview(path, 8)
  def main([path, scale | _]), do: preview(path, String.to_integer(scale))

  @doc """
  Returns the layers of frame `k` in painting order, from the sky to the house.

  Each layer is a list of `{x, y, colour}` points, and a point in a later layer
  covers whatever an earlier layer painted at the same place.
  """
  def layers(k) do
    [
      sky(k),
      stars(k),
      moon(k),
      sun(k),
      cloud(k),
      # The back hill ends where the front hill's outline begins.
      hill(@back, @front, @colours[:back], @colours[:backtop], k),
      hill(@front, List.duplicate(@h, @w), @colours[:front], @colours[:fronttop], k),
      house(k)
    ]
  end

  defp sky(k) do
    edges = Enum.zip(@sky_edges, tl(@sky_edges))

    for {colour, {from, to}} <- Enum.zip(Enum.at(@sky, k), edges),
        y <- from..(to - 1)//1,
        x <- 0..(@w - 1),
        do: {x, y, colour}
  end

  defp stars(k) do
    case Enum.at(@sparkle, k) do
      nil ->
        Enum.at(@stars, k)

      {x, y} ->
        cross = for {dx, dy} <- [{1, 0}, {-1, 0}, {0, 1}, {0, -1}], do: {x + dx, y + dy, "#66c"}
        Enum.at(@stars, k) ++ [{x, y, "#fff"} | cross]
    end
  end

  defp moon(k) do
    case Enum.at(@moon, k) do
      nil ->
        []

      {mx, my, lit, edge} ->
        for {ch, i, j} <- cells(@crescent), ch in ["x", "e"] do
          {mx + i, my + j, if(ch == "x", do: lit, else: edge)}
        end
    end
  end

  defp sun(k) do
    case Enum.at(@sun, k) do
      nil ->
        []

      {cx, cy, core, rim} ->
        for {"x", i, j} <- cells(@disc) do
          edge = j in [0, 6] or i in [0, 6] or (j in [1, 5] and i in [1, 5])
          {cx - 3 + i, cy - 3 + j, if(edge, do: rim, else: core)}
        end
    end
  end

  defp cloud(k) do
    case Enum.at(@colours[:cloud], k) do
      nil ->
        []

      top ->
        {x0, y0} = @cloud_at
        low = Enum.at(@colours[:cloudlow], k)

        for {ch, i, j} <- cells(@cloud), ch != ".",
            do: {x0 + i, y0 + j, if(ch == "#", do: top, else: low)}
    end
  end

  defp hill(contour, below, body, top, k) do
    body = Enum.at(body, k)
    top = Enum.at(top, k)

    for {{from, to}, x} <- Enum.with_index(Enum.zip(contour, below)),
        y <- from..(to - 1)//1,
        do: {x, y, if(y == from, do: top, else: body)}
  end

  defp house(k) do
    {x0, y0} = @house_at

    for {ch, i, j} <- cells(@house), Map.has_key?(@house_key, ch),
        do: {x0 + i, y0 + j, Enum.at(@colours[@house_key[ch]], k)}
  end

  # {character, column, row} for every character of a grid.
  defp cells(rows) do
    for {row, j} <- Enum.with_index(rows),
        {ch, i} <- Enum.with_index(String.graphemes(row)),
        do: {ch, i, j}
  end

  # Both outputs ignore points outside the 32x24 frame.
  defp inside?({x, y, _colour}), do: x in 0..(@w - 1) and y in 0..(@h - 1)

  # Frame k as a map from {x, y} to the colour of the topmost layer there.
  # Only the PNG preview needs this; the SVG keeps the layers.
  defp flat(k) do
    for layer <- layers(k), {x, y, colour} = point <- layer, inside?(point), into: %{} do
      {{x, y}, colour}
    end
  end

  # The SVG

  @doc """
  Returns all frames as one SVG, URL-encoded for a `data:` URI.

  Frame `k` is moved 32 * `k` units to the right, so the frames line up in a
  160 x 24 view box. Points of the same layer and colour are collected across
  all frames before they are converted into paths, which keeps the number of
  `<path>` elements small.
  """
  def svg do
    paths =
      0..(@n - 1)
      |> Enum.map(fn k -> Enum.map(layers(k), &shift(&1, k)) end)
      |> Enum.zip_with(&Enum.concat/1)
      |> Enum.flat_map(&layer_paths/1)

    doc =
      "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 #{@w * @n} #{@h}' " <>
        "shape-rendering='crispEdges'>#{Enum.join(paths)}</svg>"

    doc
    |> String.replace("#", "%23")
    |> String.replace("<", "%3C")
    |> String.replace(">", "%3E")
  end

  # Moves a layer of frame k to that frame's place in the strip.
  defp shift(layer, k) do
    for {x, y, c} = point <- layer, inside?(point), do: {x + k * @w, y, c}
  end

  # One path per colour. Runs are sorted by colour first, so chunk_by sees all
  # runs of a colour in one block.
  defp layer_paths(points) do
    points
    |> runs()
    |> Enum.chunk_by(fn {_x, _y, _w, colour} -> colour end)
    |> Enum.map(fn [{_, _, _, colour} | _] = runs -> path(colour, runs) end)
  end

  # Horizontal runs {x, y, width, colour}: neighbouring points of one colour on
  # the same row are joined.
  defp runs(points) do
    points
    |> Enum.uniq()
    |> Enum.sort_by(fn {x, y, colour} -> {colour, y, x} end)
    |> Enum.reduce([], fn
      {x, y, colour}, [{x0, y, w, colour} | rest] when x0 + w == x -> [{x0, y, w + 1, colour} | rest]
      {x, y, colour}, runs -> [{x, y, 1, colour} | runs]
    end)
    |> Enum.reverse()
  end

  # Runs with the same x and width on consecutive rows are merged into one
  # rectangle {x, y, width, height}. The map key is the row the next run would
  # need to be on to extend the rectangle.
  defp rects(runs) do
    runs
    |> Enum.sort_by(fn {x, y, _w} -> {y, x} end)
    |> Enum.reduce(%{}, fn {x, y, w}, open ->
      case Map.pop(open, {x, w, y}) do
        {nil, open} -> Map.put(open, {x, w, y + 1}, {x, y, w, 1})
        {{x, top, w, h}, open} -> Map.put(open, {x, w, y + 1}, {x, top, w, h + 1})
      end
    end)
    |> Map.values()
  end

  # The first rectangle starts with an absolute move (M) and every later one
  # with a relative move (m) from the previous rectangle, because the offsets
  # are usually shorter to write than the coordinates.
  defp path(colour, runs) do
    {moves, _last} =
      runs
      |> Enum.map(fn {x, y, w, _colour} -> {x, y, w} end)
      |> rects()
      |> Enum.sort_by(fn {x, y, _w, _h} -> {y, x} end)
      |> Enum.map_reduce(nil, fn
        {x, y, w, h}, nil -> {"M#{x} #{y}h#{w}v#{h}h-#{w}z", {x, y}}
        {x, y, w, h}, {px, py} -> {"m#{x - px} #{y - py}h#{w}v#{h}h-#{w}z", {x, y}}
      end)

    "<path fill='#{colour}' d='#{Enum.join(moves)}'/>"
  end

  # The preview

  # PNG preview, encoded directly so that no image library is needed.
  @doc """
  Writes all frames side by side to a PNG at `path`.

  Every pixel of the drawing becomes a `scale` x `scale` block, and the frames
  are separated by a grey gap of a quarter of that size (at least one pixel).
  The image is only meant for checking the drawing; the blog uses the SVG.
  """
  def preview(path, scale) do
    gap = max(div(scale, 4), 1)
    frames = for k <- 0..(@n - 1), do: flat(k)
    grey = :binary.copy(<<0x88, 0x88, 0x88>>, gap)

    rows =
      Enum.flat_map(0..(@h - 1), fn y ->
        row =
          frames
          |> Enum.map(fn image ->
            for x <- 0..(@w - 1), into: <<>>, do: :binary.copy(rgb(image[{x, y}]), scale)
          end)
          |> Enum.intersperse(grey)
          |> IO.iodata_to_binary()

        List.duplicate(row, scale)
      end)

    File.write!(path, png((@w * scale + gap) * @n - gap, @h * scale, rows))
  end

  # A pixel that no layer paints is drawn in magenta, which makes holes in the
  # scene obvious. For "#rgb", each hex digit d becomes the byte d * 17, so f
  # gives 255.
  defp rgb(nil), do: rgb("#f0f")
  defp rgb("#" <> hex) do
    for <<digit <- hex>>, into: <<>>, do: <<String.to_integer(<<digit>>, 16) * 17>>
  end

  # Smallest valid PNG for this purpose: 8-bit RGB without interlacing, every
  # scanline prefixed with filter type 0, all pixel data in one IDAT chunk.
  defp png(width, height, rows) do
    pixels = for row <- rows, into: <<>>, do: <<0, row::binary>>

    [
      <<0x89, "PNG\r\n", 0x1A, "\n">>,
      chunk("IHDR", <<width::32, height::32, 8, 2, 0, 0, 0>>),
      chunk("IDAT", :zlib.compress(pixels)),
      chunk("IEND", <<>>)
    ]
  end

  # The CRC covers the chunk type and data, not the length field.
  defp chunk(type, data) do
    [<<byte_size(data)::32>>, type, data, <<:erlang.crc32([type, data])::32>>]
  end
end

Lights.main(System.argv())
