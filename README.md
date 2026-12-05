# blog

Source of my personal website, [canarikan.com](https://canarikan.com): the page layout in `index.html`, the stylesheet, the icons and the scripts that build the site. Posts are Markdown files in subfolders next to `index.html`, and the generator writes the finished site to `_site/`.

```sh
elixir build.exs
```

The site is static HTML and CSS without any JavaScript. A few parts of it work in ways that are not obvious from the markup:

- The theme switch in the header is a plain link. The build writes every page twice, as `page.html` and `page.flip.html`, and the second copy uses the other colour theme and links only to other `.flip.html` pages, so the chosen theme stays the same from page to page.
- The switch itself is a 32 × 24 pixel-art picture of a house at five times of day. Clicking it plays the frames between day and night as a stepped CSS animation.
- Twelve marbles move across the background, and a Game of Life runs behind the headings. On post pages both decelerate over 2.5 seconds and stop, which is done with precomputed keyframes.
- The tabs on the left switch between the blog and the archive with `:target` and `:has()`.

## Scripts

Three scripts generate the parts of the site that are not written by hand. Each one is a single Elixir file here; the same code, split into modules and documented in more detail, is in a separate repository.

| Script | What it writes | Modular version |
|---|---|---|
| `build.exs` | the complete site in `_site/` | [blog-builder](https://github.com/rengirengine/blog-builder) |
| `lights.exs` | the `--icon-lights` picture in `style.css` | [windowlight](https://github.com/rengirengine/windowlight) |
| `halt.exs` | the generated keyframes in the "slow stop" section of `style.css` | [marble-halt](https://github.com/rengirengine/marble-halt) |

```sh
elixir lights.exs             # prints a new --icon-lights line
elixir halt.exs style.css     # prints new keyframes for the slow stop
```

The Elixir scripts need nothing but Elixir (1.16 or newer for `build.exs`). `build.py`, `lights.py` and `halt.py` are the older Python versions of the same scripts; they need only Python 3, except for the PNG preview of `lights.py`, which uses Pillow.
