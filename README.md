# blog

This repository contains the source of my personal website, [canarikan.com](https://canarikan.com). It includes the layout of the home page in `index.html`, the stylesheets, the pictures and the build script. Posts are Markdown files in folders beside `index.html`, for example in `2026/`. To generate the finished site in `_site/`, run the following command. It requires Python 3 and no other packages.

```sh
python3 build.py
```

The site consists of static HTML and CSS. It does not use JavaScript.

- The switch between day and night in the header is an ordinary link. All pages are generated twice, as `page.html` and `page.flip.html`. In the second copy, which uses the opposite color theme, all links point to other `.flip.html` pages. As a result, readers keep their chosen theme as they move from page to page.
- Twelve marbles roll across the background and bounce off the panels of the page. Conway's Game of Life runs on a separate dark screen.
- On post pages, the marbles and the Game of Life slow down to a halt over 2.5 seconds. The keyframes for this are computed in advance.
- The build also writes an RSS feed to `rss.xml`.

## Scripts

| Script | Output |
|---|---|
| `build.py` | the complete site in `_site/` |
| `_tools/lights.py` | the picture of the day and night switch, `assets/icons/lights.png` |
| `_tools/favicon.py` | the icons in `assets/favicons/` |
| `_tools/roll.py` | the paths of the marbles in `assets/css/marbles.css` |
| `_tools/halt.py` | the keyframes of the slow stop in `assets/css/marbles.css` |

After a change to the layout, run `roll.py` first and `halt.py` second.

```sh
python3 _tools/roll.py assets/css/marbles.css
python3 _tools/halt.py assets/css/marbles.css
```

Earlier versions of these scripts in Elixir are published as [blog-builder](https://github.com/rengirengine/blog-builder), [windowlight](https://github.com/rengirengine/windowlight) and [marble-halt](https://github.com/rengirengine/marble-halt).
