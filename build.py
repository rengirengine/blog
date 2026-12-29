import html
import os
import posixpath
import re
import shutil
import struct
import sys
import unicodedata
from datetime import date, datetime, timezone
from email.utils import format_datetime
from urllib.parse import quote, unquote

ROOT = os.path.dirname(os.path.abspath(__file__))
OUT_NAME = "_site"
OUT = os.path.join(ROOT, OUT_NAME)

URL = "https://canarikan.com/"  # where the site is published; the feed needs full addresses
FEED = "rss.xml"  # the RSS feed; set URL to "" to go without one
FEED_POSTS = 20  # how many posts the feed carries
FRONT = 12  # how many posts the home page shows
RECENT = 5  # how many posts the "Recent posts" lists show
EMBED = 8000  # pictures of up to this many bytes are written into the stylesheets
MARKDOWN = (".md", ".markdown")
TOOLING = {"node_modules", "venv", "__pycache__", "package.json", "package-lock.json",
           "wrangler.toml", "wrangler.json", "wrangler.jsonc"}
CLOUDFLARE = {"_headers", "_redirects"}
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()


ESCAPABLE = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
BLOCK_TAGS = ("address|article|aside|audio|blockquote|body|canvas|center|dd|details|dialog|"
              "dir|div|dl|dt|embed|fieldset|figcaption|figure|footer|form|h[1-6]|head|"
              "header|hr|html|iframe|legend|li|main|menu|nav|object|ol|p|picture|pre|"
              "script|section|source|style|summary|svg|table|tbody|td|textarea|tfoot|th|"
              "thead|title|tr|track|ul|video")

RE_ATX = re.compile(r"^ {0,3}(#{1,6})(?=[ \t]|$)[ \t]*(.*?)(?:(?<=[ \t])#+)?[ \t]*$")
RE_SETEXT = re.compile(r"^ {0,3}(=+|-+)[ \t]*$")
RE_HR = re.compile(r"^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$")
RE_FENCE = re.compile(r"^( {0,3})(`{3,}|~{3,})(.*)$")
RE_QUOTE = re.compile(r"^ {0,3}> ?(.*)$")
RE_LIST = re.compile(r"^( {0,3})([*+-]|[0-9]{1,9}[.)])( +|$)(.*)$")
RE_HTML_BLOCK = re.compile(r"^ {0,3}(?:<!--|</?(?:%s)(?=[ \t/>]|$))" % BLOCK_TAGS, re.I | re.A)
RE_HTML_RAW = re.compile(r"^ {0,3}<(script|pre|style|textarea)(?=[ \t>]|$)", re.I | re.A)
RE_REFDEF = re.compile(
    r"^ {0,3}\[((?:[^\]\\]|\\.)+)\]:[ \t]*(<[^>\n]*>|\S+)"
    r"(?:[ \t]+(\"(?:[^\"\\]|\\.)*\"|'(?:[^'\\]|\\.)*'|\((?:[^)\\]|\\.)*\)))?[ \t]*$")
RE_NOTEDEF = re.compile(r"^ {0,3}\[\^([^\]\s]+)\]:[ \t]?(.*)$")
RE_TABLE_DELIM = re.compile(r"^ {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$")
RE_TASK = re.compile(r"^\[([ xX])\][ \t]+")
RE_WIKI = re.compile(r"\[\[([^\[\]\n]+)\]\]")
# A [[link]] is written out with this mark in place of its address, which is
# only known once every post has been read; see Names.
WIKI_MARK = ""
RE_WIKI_LINK = re.compile(r'<a href="%s(\d+)%s">(.*?)</a>' % (WIKI_MARK, WIKI_MARK), re.S)
RE_DATE_PREFIX = re.compile(r"^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}[-_ ]*")

RE_ENTITY = re.compile(r"&(?:#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});")
RE_AUTOLINK = re.compile(
    r"<([A-Za-z][A-Za-z0-9+.-]{1,31}:[^\s<>]*"
    r"|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
    r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*)>")
RE_INLINE_HTML = re.compile(
    r"<(?:[A-Za-z][A-Za-z0-9-]*"
    r"(?:\s+[A-Za-z_:][A-Za-z0-9_.:-]*(?:\s*=\s*(?:[^\s\"'=<>`]+|'[^']*'|\"[^\"]*\"))?)*\s*/?"
    r"|/[A-Za-z][A-Za-z0-9-]*\s*"
    r"|!--[\s\S]*?--)>")
RE_BARE_URL = re.compile(r"https?://[^\s<>]+")
RE_NOTEREF = re.compile(r"\[\^([^\]\s]+)\]")
RE_NOTE_MARK = re.compile(r'<sup><a href="#fn:\d+"[^>]*>\d+</a></sup>')
RE_TAG = re.compile(r"<[^>]*>")
RE_WORD = re.compile(r"\w[\w'’-]*")
RE_NOT_XML = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]")
RE_FIGURE = re.compile(r"^(<a\b[^>]*>)?(<img\b[^>]*>)(</a>)?$")
RE_SVG_TAG = re.compile(rb"<svg\b[^>]*>", re.I)
RE_SVG_LENGTH = re.compile(r"\s*([0-9]*\.?[0-9]+)\s*(px|pt|pc|mm|cm|in)?\s*$")
RE_CSS_URL = re.compile(r"""url\(\s*(["']?)([^"'()]+)\1\s*\)""")
PICTURES = {".svg": "image/svg+xml", ".png": "image/png"}
SVG_UNITS = {None: 1, "px": 1, "pt": 4 / 3, "pc": 16, "mm": 96 / 25.4, "cm": 96 / 2.54, "in": 96}
_ticks = {}


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def esc_attr(s):
    return esc(s).replace('"', "&quot;")


def plain(fragment):
    return html.unescape(RE_TAG.sub("", fragment))


def unescape_md(s):
    # Only entities that end in ";" count, so "?a=1&copy=2" stays an address.
    s = re.sub(r"\\([%s])" % re.escape(ESCAPABLE), r"\1", s)
    return RE_ENTITY.sub(lambda m: html.unescape(m.group(0)), s)


def label_key(s):
    return " ".join(s.split()).casefold()


def is_punct(c):
    kind = unicodedata.category(c)
    return kind[0] in "PS" or (kind == "Cn" and 0x1F000 <= ord(c) < 0x1FC00)


def indent_of(line):
    return len(line) - len(line.lstrip(" "))


def fence_of(line):
    m = RE_FENCE.match(line)
    if not m or (m.group(2)[0] == "`" and "`" in m.group(3)):
        return None
    return m


def starts_block(line):
    if indent_of(line) >= 4:
        return False
    m = RE_LIST.match(line)
    return bool(RE_ATX.match(line) or fence_of(line) or RE_QUOTE.match(line)
                or RE_HR.match(line) or RE_HTML_BLOCK.match(line)
                or (m and m.group(4).strip()))


def split_row(line):
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", s)]


class Delim(object):
    __slots__ = ("ch", "n", "orig", "can_open", "can_close")

    def __init__(self, ch, n, can_open, can_close):
        self.ch, self.n, self.orig = ch, n, n
        self.can_open, self.can_close = can_open, can_close


def literal(node):
    return node if isinstance(node, str) else node.ch * node.n


def emphasis(nodes):
    nodes = list(nodes)
    i = 0
    while i < len(nodes):
        closer = nodes[i]
        if not (isinstance(closer, Delim) and closer.can_close and closer.n):
            i += 1
            continue
        o = i - 1
        while o >= 0:
            d = nodes[o]
            if isinstance(d, Delim) and d.ch == closer.ch and d.can_open and d.n:
                if d.ch == "~":
                    if d.n == closer.n:
                        break
                elif not ((d.can_close or closer.can_open)
                          and (d.orig + closer.orig) % 3 == 0
                          and (d.orig % 3 or closer.orig % 3)):
                    break
            o -= 1
        if o < 0:
            i += 1
            continue
        opener = nodes[o]
        if closer.ch == "~":
            use, tag = closer.n, "del"
        elif opener.n >= 2 and closer.n >= 2:
            use, tag = 2, "strong"
        else:
            use, tag = 1, "em"
        inner = "".join(literal(x) for x in nodes[o + 1:i])
        opener.n -= use
        closer.n -= use
        nodes[o + 1:i] = ["<%s>%s</%s>" % (tag, inner, tag)]
        i = o + 2
        if not opener.n:
            del nodes[o]
            i -= 1
        if not closer.n:
            del nodes[i]
    return "".join(literal(x) for x in nodes)


class Markdown(object):
    def __init__(self, fix_href=None, shift=0, taken_ids=(), find_image=None):
        self.fix_href = fix_href or (lambda url: url)
        self.find_image = find_image or (lambda url: None)
        self.shift = shift
        self.refs = {}
        self.notes = {}
        self.note_order = []
        self.ids = set(taken_ids)
        self.headings = None
        self.images = 0
        self.wikilinks = []

    def convert(self, text):
        text = text.replace("\r\n", "\n").replace("\r", "\n").expandtabs(4)
        nodes, _ = self.parse(text.split("\n"))
        self.headings = []
        out = self.render(nodes)
        toc, self.headings = self.headings, None
        if self.note_order:
            out += "\n" + self.render_notes()
        self.headings = toc
        return out

    def parse(self, lines):
        nodes, para = [], []
        state = {"blank": False, "gap": False}
        i, n = 0, len(lines)

        def end_para():
            if para:
                nodes.append(["p", "\n".join(l.lstrip() for l in para).rstrip()])
                del para[:]

        def begin():
            if state["blank"] and nodes:
                state["gap"] = True
            state["blank"] = False

        while i < n:
            line = lines[i]
            if not line.strip():
                end_para()
                state["blank"] = True
                i += 1
                continue

            if para and (indent_of(line) >= 4 or not starts_block(line)):
                m = RE_SETEXT.match(line)
                if m:
                    text = "\n".join(l.lstrip() for l in para).rstrip()
                    del para[:]
                    nodes.append(["h", 1 if m.group(1)[0] == "=" else 2, text])
                    i += 1
                    continue
                if "|" in line and self.table_at(lines, i):
                    end_para()
                else:
                    para.append(line)
                    i += 1
                    continue

            if indent_of(line) >= 4:
                begin()
                j, code = i, []
                while j < n and (not lines[j].strip() or indent_of(lines[j]) >= 4):
                    code.append(lines[j][4:])
                    j += 1
                while code and not code[-1].strip():
                    code.pop()
                    j -= 1
                nodes.append(["code", "", "\n".join(code)])
                i = j
                continue

            m = fence_of(line)
            if m:
                end_para()
                begin()
                pad, mark, info = len(m.group(1)), m.group(2), m.group(3).strip()
                close = re.compile(r"^ {0,3}%s{%d,}[ \t]*$" % (re.escape(mark[0]), len(mark)))
                j, code = i + 1, []
                while j < n and not close.match(lines[j]):
                    code.append(re.sub(r"^ {0,%d}" % pad, "", lines[j]))
                    j += 1
                lang = unescape_md(info.split()[0]) if info else ""
                nodes.append(["code", lang, "\n".join(code)])
                i = j + 1
                continue

            m = RE_ATX.match(line)
            if m:
                end_para()
                begin()
                nodes.append(["h", len(m.group(1)), m.group(2).strip()])
                i += 1
                continue

            if para:
                m = RE_SETEXT.match(line)
                if m:
                    text = "\n".join(l.lstrip() for l in para).rstrip()
                    del para[:]
                    nodes.append(["h", 1 if m.group(1)[0] == "=" else 2, text])
                    i += 1
                    continue

            if RE_HR.match(line):
                end_para()
                begin()
                nodes.append(["hr"])
                i += 1
                continue

            if RE_QUOTE.match(line):
                end_para()
                begin()
                node, i = self.parse_quote(lines, i)
                nodes.append(node)
                continue

            m = RE_LIST.match(line)
            if m:
                marker = m.group(2)
                empty = not m.group(4).strip()
                if not para or not (empty or (marker[-1] in ".)" and int(marker[:-1]) != 1)):
                    end_para()
                    begin()
                    node, i = self.parse_list(lines, i)
                    nodes.append(node)
                    continue

            if RE_HTML_BLOCK.match(line):
                end_para()
                begin()
                node, i = self.parse_html(lines, i)
                nodes.append(node)
                continue

            if "|" in line and self.table_at(lines, i):
                end_para()
                begin()
                node, i = self.parse_table(lines, i)
                nodes.append(node)
                continue

            if not para:
                m = RE_NOTEDEF.match(line)
                if m:
                    i = self.parse_note(lines, i, m)
                    continue
                m = RE_REFDEF.match(line)
                if m:
                    key = label_key(m.group(1))
                    if key and key not in self.refs:
                        dest = m.group(2)
                        if dest.startswith("<"):
                            dest = dest[1:-1]
                        title = m.group(3)[1:-1] if m.group(3) else None
                        self.refs[key] = (unescape_md(dest),
                                          unescape_md(title) if title is not None else None)
                    i += 1
                    continue
                begin()
            para.append(line)
            i += 1

        end_para()
        return nodes, state["gap"]

    def parse_quote(self, lines, i):
        inner, n = [], len(lines)
        while i < n:
            line = lines[i]
            m = RE_QUOTE.match(line)
            if m:
                inner.append(m.group(1))
            elif line.strip() and inner and inner[-1].strip() and not starts_block(line):
                inner.append(line)
            else:
                break
            i += 1
        children, _ = self.parse(inner)
        return ["quote", children], i

    def parse_list(self, lines, i):
        n = len(lines)
        first = RE_LIST.match(lines[i]).group(2)
        ordered = first[-1] in ".)"
        start = int(first[:-1]) if ordered else 1
        items, loose = [], False
        while i < n:
            m = RE_LIST.match(lines[i])
            if not m or RE_HR.match(lines[i]) or m.group(2)[-1] != first[-1]:
                break
            pad = len(m.group(1)) + len(m.group(2))
            spaces, rest = len(m.group(3)), m.group(4)
            if not rest.strip():
                off, body = pad + 1, [""]
            elif spaces > 4:
                off, body = pad + 1, [" " * (spaces - 1) + rest]
            else:
                off, body = pad + spaces, [rest]
            i += 1
            while i < n:
                line = lines[i]
                if not line.strip():
                    body.append("")
                elif indent_of(line) >= off:
                    body.append(line[off:])
                elif body[-1] == "" or starts_block(line):
                    break
                else:
                    body.append(line)
                i += 1
            blanks = 0
            while len(body) > 1 and body[-1] == "":
                body.pop()
                blanks += 1
            items.append(body)
            if blanks:
                nxt = RE_LIST.match(lines[i]) if i < n else None
                if nxt and not RE_HR.match(lines[i]) and nxt.group(2)[-1] == first[-1]:
                    loose = True
                else:
                    i -= blanks
                    break
        parsed = []
        for body in items:
            children, gap = self.parse(body)
            loose = loose or gap
            parsed.append(children)
        return ["list", ordered, start, loose, parsed], i

    def parse_html(self, lines, i):
        n, block = len(lines), []
        raw = RE_HTML_RAW.match(lines[i])
        if lines[i].lstrip().startswith("<!--"):
            end = lambda l: "-->" in l
        elif raw:
            closing = "</%s>" % raw.group(1).lower()
            end = lambda l: closing in l.lower()
        else:
            end = None
        while i < n:
            line = lines[i]
            if end is None and not line.strip():
                break
            block.append(line)
            i += 1
            if end is not None and end(line):
                break
        return ["html", "\n".join(block)], i

    def table_at(self, lines, i):
        if i + 1 >= len(lines) or "|" not in lines[i + 1]:
            return False
        if not RE_TABLE_DELIM.match(lines[i + 1]):
            return False
        return len(split_row(lines[i])) == len(split_row(lines[i + 1]))

    def parse_table(self, lines, i):
        head = split_row(lines[i])
        aligns = []
        for cell in split_row(lines[i + 1]):
            left, right = cell.startswith(":"), cell.endswith(":")
            aligns.append("center" if left and right else "right" if right else
                          "left" if left else None)
        rows, i, n = [], i + 2, len(lines)
        while i < n and lines[i].strip() and not starts_block(lines[i]):
            cells = split_row(lines[i])
            rows.append((cells + [""] * len(head))[:len(head)])
            i += 1
        return ["table", aligns, head, rows], i

    def parse_note(self, lines, i, m):
        label, body, n = m.group(1), [m.group(2)], len(lines)
        i += 1
        while i < n:
            line = lines[i]
            if not line.strip():
                body.append("")
            elif indent_of(line) >= 4:
                body.append(line[4:])
            elif body[-1] != "" and not starts_block(line) and not RE_NOTEDEF.match(line):
                body.append(line)
            else:
                break
            i += 1
        while body and body[-1] == "":
            body.pop()
        self.notes.setdefault(label, body)
        return i

    def render(self, nodes, tight=False):
        out = []
        for node in nodes:
            kind = node[0]
            if kind == "p":
                text = self.inline(node[1])
                if tight:
                    out.append(text)
                else:
                    out.append(self.figure(text) or "<p>%s</p>" % text)
            elif kind == "h":
                level = min(6, node[1] + self.shift)
                inner = self.inline(node[2])
                hid = self.new_id(plain(inner))
                if self.headings is not None:
                    self.headings.append((level, hid, " ".join(plain(inner).split())))
                out.append('<h%d id="%s">%s</h%d>' % (level, hid, inner, level))
            elif kind == "code":
                cls = ' class="language-%s"' % esc_attr(node[1]) if node[1] else ""
                out.append("<pre><code%s>%s</code></pre>" % (cls, esc(node[2])))
            elif kind == "hr":
                out.append("<hr>")
            elif kind == "quote":
                out.append("<blockquote>\n%s\n</blockquote>" % self.render(node[1]))
            elif kind == "list":
                out.append(self.render_list(*node[1:]))
            elif kind == "html":
                out.append(node[1])
            elif kind == "table":
                out.append(self.render_table(*node[1:]))
        return "\n".join(out)

    def render_list(self, ordered, start, loose, items):
        tag = "ol" if ordered else "ul"
        attr = ' start="%d"' % start if ordered and start != 1 else ""
        lis = []
        for children in items:
            box = ""
            if children and children[0][0] == "p":
                m = RE_TASK.match(children[0][1])
                if m:
                    box = '<input type="checkbox" disabled%s> ' % (
                        " checked" if m.group(1) != " " else "")
                    children = [["p", children[0][1][m.end():]]] + children[1:]
            body = self.render(children, tight=not loose)
            if box:
                body = body.replace("<p>", "<p>" + box, 1) if loose else box + body
            lis.append("<li>\n%s\n</li>" % body if loose else "<li>%s</li>" % body)
        return "<%s%s>\n%s\n</%s>" % (tag, attr, "\n".join(lis), tag)

    def render_table(self, aligns, head, rows):
        def row(cells, cell_tag):
            out = []
            for cell, align in zip(cells, aligns):
                style = ' style="text-align: %s"' % align if align else ""
                out.append("<%s%s>%s</%s>" % (cell_tag, style, self.inline(cell), cell_tag))
            return "<tr>" + "".join(out) + "</tr>"
        out = ['<div class="wide">', "<table>", "<thead>", row(head, "th"), "</thead>"]
        if rows:
            out += ["<tbody>"] + [row(r, "td") for r in rows] + ["</tbody>"]
        return "\n".join(out + ["</table>", "</div>"])

    def render_notes(self):
        items, k = [], 0
        while k < len(self.note_order):
            label = self.note_order[k]
            k += 1
            children, _ = self.parse(self.notes[label])
            body = self.render(children)
            back = ' <a href="#fnref:%d" class="back" aria-label="Back to the text">&#8617;</a>' % k
            body = body[:-4] + back + "</p>" if body.endswith("</p>") else body + back
            items.append('<li id="fn:%d">%s</li>' % (k, body))
        return '<section class="footnotes">\n<ol>\n%s\n</ol>\n</section>' % "\n".join(items)

    def figure(self, text):
        # An image standing alone in its paragraph becomes a figure. Its title,
        # if it has one, is shown as the caption, and the picture links to the
        # full-size file unless the author already put it inside a link.
        m = RE_FIGURE.match(text.strip())
        if not m or bool(m.group(1)) != bool(m.group(3)):
            return None
        img, caption = m.group(2), ""
        t = re.search(r'\stitle="([^"]*)"', img)
        if t:
            img, caption = img[:t.start()] + img[t.end():], t.group(1).strip()
        if m.group(1):
            pic = m.group(1) + img + m.group(3)
        else:
            src = re.search(r'\ssrc="([^"]*)"', img)
            if src and not src.group(1).lower().startswith("data:"):
                pic = '<a class="full" href="%s">%s</a>' % (src.group(1), img)
            else:
                pic = img
        if caption:
            return "<figure>\n%s\n<figcaption>%s</figcaption>\n</figure>" % (pic, caption)
        return "<figure>\n%s\n</figure>" % pic

    def image(self, url, alt, title):
        attrs = ['src="%s"' % esc_attr(self.href(url, image=True)), 'alt="%s"' % esc_attr(alt)]
        if title:
            attrs.append('title="%s"' % esc_attr(title))
        size = self.find_image(url)
        if size:
            attrs.append('width="%d" height="%d"' % size)
        if self.images:
            attrs.append('loading="lazy"')
        self.images += 1
        return "<img %s>" % " ".join(attrs)

    def new_id(self, text):
        base = re.sub(r"[^\w\- ]", "", text.casefold()).strip()
        base = re.sub(r"[\s-]+", "-", base) or "section"
        hid, k = base, 2
        while hid in self.ids:
            hid, k = "%s-%d" % (base, k), k + 1
        self.ids.add(hid)
        return hid

    def wikilink(self, raw):
        # [[name]], [[name|shown text]], [[name#heading]] or [[#heading]].
        # Without shown text the link reads as typed, minus any folders and
        # .md, with "›" for the "#".
        raw = unescape_md(raw)
        target, _, alias = raw.partition("|")
        target, _, fragment = target.partition("#")
        target, fragment, alias = target.strip(), fragment.strip(), alias.strip()
        if not alias:
            name = re.sub(r"\.(?:md|markdown)$", "", target.rstrip("/").rsplit("/", 1)[-1], flags=re.I)
            alias = "%s › %s" % (name, fragment) if name and fragment else name or fragment
        self.wikilinks.append((raw, target, fragment))
        return '<a href="%s%d%s">%s</a>' % (WIKI_MARK, len(self.wikilinks) - 1, WIKI_MARK, esc(alias))

    def note_ref(self, label):
        first = label not in self.note_order
        if first:
            self.note_order.append(label)
        k = self.note_order.index(label) + 1
        anchor = ' id="fnref:%d"' % k if first else ""
        return '<sup><a href="#fn:%d"%s>%d</a></sup>' % (k, anchor, k)

    def inline(self, text):
        nodes, brackets, buf = [], [], []
        i, n = 0, len(text)
        in_anchor = False

        def flush():
            if buf:
                nodes.append(esc("".join(buf)))
                del buf[:]

        while i < n:
            c = text[i]

            if c == "\\" and i + 1 < n and text[i + 1] in ESCAPABLE:
                buf.append(text[i + 1])
                i += 2
                continue

            if c == "\\" and i + 1 < n and text[i + 1] == "\n":
                flush()
                nodes.append("<br>\n")
                i += 2
                continue

            if c == "`":
                j = i
                while j < n and text[j] == "`":
                    j += 1
                ticks = j - i
                if ticks not in _ticks:
                    _ticks[ticks] = re.compile(r"(?<!`)`{%d}(?!`)" % ticks)
                m = _ticks[ticks].search(text, j)
                if m:
                    code = text[j:m.start()].replace("\n", " ")
                    if code[:1] == " " and code[-1:] == " " and code.strip():
                        code = code[1:-1]
                    flush()
                    nodes.append("<code>%s</code>" % esc(code))
                    i = m.end()
                else:
                    buf.append(text[i:j])
                    i = j
                continue

            if c == "<":
                m = RE_AUTOLINK.match(text, i)
                if m:
                    url = m.group(1)
                    href = url if ":" in url else "mailto:" + url
                    flush()
                    nodes.append('<a href="%s">%s</a>' % (esc_attr(self.href(href)), esc(url)))
                    i = m.end()
                    continue
                m = RE_INLINE_HTML.match(text, i)
                if m:
                    tag = m.group(0).lower()
                    if re.match(r"<a[\s>]", tag):
                        in_anchor = True
                    elif tag.startswith("</a"):
                        in_anchor = False
                    flush()
                    nodes.append(m.group(0))
                    i = m.end()
                    continue

            if c == "&":
                m = RE_ENTITY.match(text, i)
                if m:
                    flush()
                    nodes.append(m.group(0))
                    i = m.end()
                    continue

            if c == "!" and text.startswith("[", i + 1):
                flush()
                nodes.append("![")
                brackets.append([len(nodes) - 1, True, i + 2, True])
                i += 2
                continue

            if c == "[":
                m = RE_WIKI.match(text, i)
                if m and m.group(1).partition("|")[0].strip(" \t#"):
                    flush()
                    nodes.append(self.wikilink(m.group(1)))
                    for b in brackets:
                        if not b[1]:
                            b[3] = False
                    i = m.end()
                    continue
                m = RE_NOTEREF.match(text, i)
                if m and m.group(1) in self.notes:
                    flush()
                    nodes.append(self.note_ref(m.group(1)))
                    i = m.end()
                    continue
                flush()
                nodes.append("[")
                brackets.append([len(nodes) - 1, False, i + 1, True])
                i += 1
                continue

            if c == "]" and brackets:
                at, image, label_at, active = brackets.pop()
                hit = self.link_tail(text, i + 1, text[label_at:i], image) if active else None
                if hit:
                    flush()
                    url, title, end = hit
                    inner = emphasis(nodes[at + 1:])
                    if image:
                        tag = self.image(url, plain(inner), title)
                    else:
                        title = ' title="%s"' % esc_attr(title) if title else ""
                        tag = '<a href="%s"%s>%s</a>' % (esc_attr(self.href(url)), title, inner)
                        for b in brackets:
                            if not b[1]:
                                b[3] = False
                    del nodes[at:]
                    nodes.append(tag)
                    i = end
                    continue

            if c in "*_~":
                j = i
                while j < n and text[j] == c:
                    j += 1
                before = text[i - 1] if i else " "
                after = text[j] if j < n else " "
                left = not after.isspace() and (
                    not is_punct(after) or before.isspace() or is_punct(before))
                right = not before.isspace() and (
                    not is_punct(before) or after.isspace() or is_punct(after))
                if c == "_":
                    can_open = left and (not right or is_punct(before))
                    can_close = right and (not left or is_punct(after))
                else:
                    can_open, can_close = left, right
                if c == "~" and j - i > 2:
                    buf.append(text[i:j])
                else:
                    flush()
                    nodes.append(Delim(c, j - i, can_open, can_close))
                i = j
                continue

            if c == "\n":
                pending = "".join(buf)
                kept = pending.rstrip(" ")
                hard = len(pending) - len(kept) >= 2
                del buf[:]
                buf.append(kept)
                flush()
                nodes.append("<br>\n" if hard else "\n")
                i += 1
                continue

            if c == "h" and not brackets and not in_anchor and (
                    not i or text[i - 1].isspace() or text[i - 1] in "(*_~\"'"):
                m = RE_BARE_URL.match(text, i)
                if m:
                    url = m.group(0)
                    while url and (url[-1] in ".,:;!?*_~'\"" or
                                   (url[-1] == ")" and url.count(")") > url.count("("))):
                        url = url[:-1]
                    if "." in url.split("//", 1)[1]:
                        flush()
                        nodes.append('<a href="%s">%s</a>' % (esc_attr(self.href(url)), esc(url)))
                        i += len(url)
                        continue

            buf.append(c)
            i += 1

        flush()
        return emphasis(nodes)

    def link_tail(self, text, i, label, image=False):
        n = len(text)
        if i < n and text[i] == "(":
            j = i + 1
            while j < n and text[j].isspace():
                j += 1
            if j < n and text[j] == "<":
                k = j + 1
                while k < n and text[k] not in "<>\n":
                    k += 2 if text[k] == "\\" else 1
                dest, j = (text[j + 1:k], k + 1) if k < n and text[k] == ">" else (None, j)
            else:
                k, depth = j, 0
                while k < n:
                    ch = text[k]
                    if ch == "\\" and k + 1 < n and text[k + 1] in ESCAPABLE:
                        k += 2
                        continue
                    if ch == "(":
                        depth += 1
                    elif ch == ")":
                        if not depth:
                            break
                        depth -= 1
                    elif ch.isspace() or ord(ch) < 32:
                        break
                    k += 1
                dest, j = (text[j:k], k) if not depth else (None, j)
            if dest is not None:
                k = j
                while k < n and text[k].isspace():
                    k += 1
                title = None
                if k > j and k < n and text[k] in "\"'(":
                    close = ")" if text[k] == "(" else text[k]
                    t = k + 1
                    while t < n and text[t] != close:
                        t += 2 if text[t] == "\\" else 1
                    if t < n:
                        title, k = text[k + 1:t], t + 1
                        while k < n and text[k].isspace():
                            k += 1
                if k < n and text[k] == ")":
                    return (unescape_md(dest), unescape_md(title) if title else None, k + 1)
            if image:
                hit = self.loose_image(text, i)
                if hit:
                    return hit
        if i < n and text[i] == "[":
            k = text.find("]", i + 1)
            if k > 0:
                ref = text[i + 1:k] or label
                hit = self.refs.get(label_key(ref))
                return (hit[0], hit[1], k + 1) if hit else None
        hit = self.refs.get(label_key(label))
        return (hit[0], hit[1], i) if hit else None

    def loose_image(self, text, i):
        # CommonMark wants <...> around a destination that contains spaces, but
        # names like "Screenshot 2026-11-07 at 10.00.00.png" are common enough
        # that an image takes them as they are: everything up to the matching
        # ")", minus an optional quoted title at the end.
        n, k, depth = len(text), i + 1, 0
        while k < n and text[k] != "\n":
            if text[k] == "\\":
                k += 2
                continue
            if text[k] == "(":
                depth += 1
            elif text[k] == ")":
                if not depth:
                    break
                depth -= 1
            k += 1
        if k >= n or text[k] != ")":
            return None
        dest, title = text[i + 1:k].strip(), None
        m = re.match(r"(.*?)\s+(\"(?:[^\"\\]|\\.)*\"|'(?:[^'\\]|\\.)*')$", dest, re.S)
        if m:
            dest, title = m.group(1), m.group(2)[1:-1]
        if dest.startswith("<") and dest.endswith(">"):
            dest = dest[1:-1]
        if not dest:
            return None
        return (unescape_md(dest), unescape_md(title) if title else None, k + 1)

    def href(self, url, image=False):
        if not image:
            url = self.fix_href(url)
        return quote(url, safe="/:#?&=+%@!$'()*,;~[]")


class Post(object):
    pass


class Folder(object):
    def __init__(self, name, path):
        self.name, self.path = name, path
        self.folders, self.posts = {}, []

    def sorted_folders(self):
        # years first, the newest on top, like the posts; then the rest by name
        folders = sorted(self.folders.values(), key=lambda f: natural(f.name))
        years = [f for f in folders if re.match(r"[0-9]{4}$", f.name)]
        return years[::-1] + [f for f in folders if f not in years]

    def sorted_posts(self):
        dated = sorted((p for p in self.posts if p.date), key=lambda p: (p.date, natural(p.text)))
        undated = sorted((p for p in self.posts if not p.date), key=lambda p: natural(p.text))
        return dated[::-1] + undated

    def walk(self):
        # in the order of the archive: a folder's own posts, then its folders
        for p in self.sorted_posts():
            yield p
        for f in self.sorted_folders():
            for p in f.walk():
                yield p

    def count(self):
        return len(self.posts) + sum(f.count() for f in self.folders.values())


def natural(s):
    return [int(t) if k % 2 else t.casefold() for k, t in enumerate(re.split(r"([0-9]+)", s))]


def front_matter(text):
    m = re.match(r"\A---[ \t]*\n(.*?\n)?(?:---|\.\.\.)[ \t]*(?:\n|\Z)", text, re.S)
    if not m:
        return {}, text
    meta = {}
    for line in (m.group(1) or "").splitlines():
        key, sep, value = line.partition(":")
        if sep and key.strip() and not line[:1].isspace() and not line.startswith("#"):
            value = value.strip()
            if len(value) > 1 and value[0] == value[-1] and value[0] in "'\"":
                value = value[1:-1]
            meta[key.strip().lower()] = value
    return meta, text[m.end():]


def parse_date(s):
    m = re.match(r"\s*([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})", s or "")
    if not m:
        return None
    try:
        return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    except ValueError:
        return None


def nice_date(d):
    return "%02d %s %d" % (d.day, MONTHS[d.month - 1], d.year)


def time_tag(d):
    return '<time datetime="%s">%s</time>' % (d.isoformat(), nice_date(d))


def leading_h1(body):
    lines = body.split("\n")
    k = 0
    while k < len(lines) and not lines[k].strip():
        k += 1
    if k < len(lines):
        m = RE_ATX.match(lines[k].expandtabs(4))
        if m and len(m.group(1)) == 1 and m.group(2).strip():
            return m.group(2).strip(), "\n".join(lines[k + 1:])
        if (k + 1 < len(lines) and lines[k].strip() and indent_of(lines[k]) < 4
                and re.match(r"^ {0,3}=+[ \t]*$", lines[k + 1])):
            return lines[k].strip(), "\n".join(lines[k + 2:])
    return None, body


def read_post(path, rel, taken_ids):
    raw = open(path, "rb").read()
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        text = raw.decode("utf-8", "replace")
        warn("%s is not UTF-8; odd characters were replaced" % rel)
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    meta, body = front_matter(text)
    if meta.get("draft", "").lower() in ("true", "yes", "1"):
        return None

    post = Post()
    post.rel = rel
    post.dirs = rel.split("/")[:-1]
    post.file = rel.split("/")[-1]
    stem = os.path.splitext(post.file)[0]
    post.out = "/".join(post.dirs + [stem + ".html"])
    post.date = parse_date(meta.get("date")) or parse_date(stem)
    post.lang = meta.get("lang")

    md = Markdown(fix_href=md_to_html, shift=1, taken_ids=taken_ids, find_image=image_finder(rel))
    heading, rest = leading_h1(body)
    if meta.get("title"):
        post.html = esc(meta["title"])
        if heading and label_key(plain(md.inline(heading))) == label_key(meta["title"]):
            body = rest
    elif heading:
        post.html, body = md.inline(heading), rest
    else:
        name = RE_DATE_PREFIX.sub("", stem) or stem
        name = " ".join(re.split(r"[-_\s]+", name)).strip()
        post.html = esc(name[:1].upper() + name[1:])
    post.text = " ".join(plain(post.html).split())
    post.stem = stem

    post.body = md.convert(body)
    post.headings = md.headings
    post.wikilinks = md.wikilinks
    # The description goes in the page's <meta> and in the note of the post's
    # row; the summary, which is longer, goes in the feed. Both are the front
    # matter's description if there is one, otherwise the start of the first
    # paragraph, or of the whole text if it has none.
    lead = meta.get("description")
    if lead:
        post.description = post.summary = lead
    else:
        lead = ""
        for para in re.findall(r"<p>(.*?)</p>", post.body, re.S):
            lead = " ".join(plain(RE_NOTE_MARK.sub("", para)).split())
            if lead:
                break
        if not lead:
            text = re.sub(r"<(script|style)\b.*?</\1\s*>", " ", post.body, flags=re.S | re.I)
            lead = " ".join(plain(text).split())
        post.description = shorten(lead, 160)
        post.summary = shorten(lead, 320)
    post.words = len(RE_WORD.findall(plain(post.body)))
    return post


def shorten(text, limit):
    if len(text) <= limit:
        return text
    return text[:limit - 3].rsplit(" ", 1)[0].rstrip(",;:.") + "…"


def name_key(s):
    # "A Static Site", "a-static-site" and "a_static_site" are the same name,
    # and so are "İstanbul" and "istanbul".
    s = unicodedata.normalize("NFKD", s.casefold())
    s = "".join(c for c in s if not unicodedata.combining(c))
    return " ".join(re.sub(r"[\W_]+", " ", s).split())


class Names(object):
    """Works out which post a [[link]] means. A name can be the post's file
    name, with or without its date, or its title; case, accents and
    punctuation don't matter. Put folders in front ([[notes/zig/comptime]],
    from the top or from the linking post's folder) to pick between posts
    with the same name. "#heading" links to a heading by its text."""

    def __init__(self, posts, drafts):
        self.posts = posts
        for p in posts:
            p.keys = (name_key(p.stem), name_key(RE_DATE_PREFIX.sub("", p.stem)), name_key(p.text))
        self.drafts = {}
        for rel in drafts:
            stem = os.path.splitext(rel.split("/")[-1])[0]
            for key in (name_key(stem), name_key(RE_DATE_PREFIX.sub("", stem))):
                self.drafts.setdefault(key, rel)
        self.warned = set()

    def warn(self, post, raw, message):
        if (post.rel, raw, message) not in self.warned:
            self.warned.add((post.rel, raw, message))
            warn("%s: [[%s]] %s" % (post.rel, raw, message))

    def in_folder(self, here, folder):
        def posts_in(path):
            path = posixpath.normpath(path) if path else "."
            if path == ".." or path.startswith("../"):
                return []
            want = [name_key(s) for s in path.split("/") if s != "."]
            return [p for p in self.posts if [name_key(d) for d in p.dirs] == want]
        found = posts_in(folder.strip("/"))
        if found or folder.startswith("/"):
            return found
        return posts_in("/".join(here.dirs + [folder]))

    def find(self, here, raw, target):
        folder, _, name = target.rpartition("/")
        key = name_key(re.sub(r"\.(?:md|markdown)$", "", name, flags=re.I))
        if not key:
            self.warn(here, raw, "matches no post")
            return None
        pool = self.in_folder(here, folder) if folder else self.posts
        for tier in range(3):
            hits = [p for p in pool if p.keys[tier] == key]
            if not hits:
                continue
            near = sorted([p for p in hits if p.dirs == here.dirs] or hits, key=lambda p: natural(p.rel))
            if len(near) > 1:
                self.warn(here, raw, "could mean %s; using the first, put its folder in "
                          "front to pick another" % " or ".join(p.rel for p in near))
            return near[0]
        if not folder and key in self.drafts:
            self.warn(here, raw, "is a draft (%s), so it shows as not written yet" % self.drafts[key])
        else:
            self.warn(here, raw, "matches no post")
        return None

    def link(self, here, n, label):
        raw, target, fragment = here.wikilinks[n]
        there = self.find(here, raw, target) if target else here
        if there is None:
            return '<span class="missing" title="Not written yet">%s</span>' % label
        href = link(here, there)
        if fragment:
            key = name_key(fragment)
            hid = next((h for _, h, text in there.headings
                        if key in (name_key(text), name_key(h))), None)
            if hid:
                href = ("" if there is here else href) + "#" + quote(hid)
            else:
                self.warn(here, raw, "has no heading called %s" % fragment)
        title = "" if there is here else ' title="%s"' % esc_attr(there.text)
        return '<a href="%s"%s>%s</a>' % (esc_attr(href), title, label)

    def resolve(self, post):
        def sub(m):
            return self.link(post, int(m.group(1)), m.group(2))
        post.body = RE_WIKI_LINK.sub(sub, post.body)
        post.html = RE_WIKI_LINK.sub(sub, post.html)


def md_to_html(url):
    if re.match(r"^(?:[A-Za-z][A-Za-z0-9+.-]*:|/|#)", url):
        return url
    path, sep, frag = url.partition("#")
    path, qsep, query = path.partition("?")
    for ext in MARKDOWN:
        if path.lower().endswith(ext):
            path = path[:-len(ext)] + ".html"
            break
    return path + qsep + query + sep + frag


def image_finder(post_rel):
    """Returns a function that, given an image URL from the post at post_rel,
    gives the picture's (width, height), or None for remote images and
    formats it can't read. Local images that won't be published get a
    warning, since they would show up as broken pictures."""
    here = os.path.dirname(post_rel)

    def find(url):
        if re.match(r"^(?:[A-Za-z]:[\\/]|file:)", url, re.I | re.A):
            warn("%s: image %s points at a file on your computer, not in the site folder"
                 % (post_rel, url))
            return None
        if re.match(r"^(?:[A-Za-z][A-Za-z0-9+.-]*:|//)", url):
            return None
        path = unquote(url.partition("#")[0].partition("?")[0])
        if not path:
            return None
        rel = os.path.normpath(path.lstrip("/") if path.startswith("/") else os.path.join(here, path))
        rel = rel.replace(os.sep, "/")
        if rel == ".." or rel.startswith("../"):
            warn("%s: image %s is outside the site folder" % (post_rel, url))
            return None
        built = os.path.join(OUT, rel)
        if not os.path.isfile(built):
            if os.path.isfile(os.path.join(ROOT, rel)):
                warn("%s: image %s is in a folder that is not published" % (post_rel, url))
            else:
                warn("%s: image %s not found" % (post_rel, url))
            return None
        return image_size(built)

    return find


def image_size(path):
    """(width, height) of a PNG, GIF, JPEG, WebP or SVG file, or None."""
    try:
        with open(path, "rb") as fh:
            head = fh.read(30)
            if head.startswith(b"\x89PNG\r\n\x1a\n") and head[12:16] == b"IHDR":
                return struct.unpack(">II", head[16:24])
            if head[:6] in (b"GIF87a", b"GIF89a"):
                return struct.unpack("<HH", head[6:10])
            if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
                return webp_size(head)
            if head[:2] == b"\xff\xd8":
                return jpeg_size(fh)
            if path.lower().endswith((".svg", ".svgz")):
                fh.seek(0)
                return svg_size(fh.read(65536))
    except (OSError, struct.error, ValueError):
        pass
    return None


def webp_size(head):
    chunk = head[12:16]
    if chunk == b"VP8 " and head[23:26] == b"\x9d\x01\x2a":
        w, h = struct.unpack("<HH", head[26:30])
        return w & 0x3FFF, h & 0x3FFF
    if chunk == b"VP8L" and head[20:21] == b"\x2f":
        bits = struct.unpack("<I", head[21:25])[0]
        return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
    if chunk == b"VP8X" and len(head) == 30:
        return (1 + int.from_bytes(head[24:27], "little"),
                1 + int.from_bytes(head[27:30], "little"))
    return None


def jpeg_size(fh):
    # Walk the segments up to the frame header. Phone pictures are often
    # stored sideways with an Exif note to turn them, and browsers do turn
    # them, so the width and height are swapped for those.
    fh.seek(2)
    turned = False
    while True:
        b = fh.read(1)
        while b and b != b"\xff":
            b = fh.read(1)
        while b == b"\xff":
            b = fh.read(1)
        if not b or b in (b"\xd9", b"\xda"):
            return None
        marker = b[0]
        if marker == 0x01 or 0xD0 <= marker <= 0xD8:
            continue
        length = struct.unpack(">H", fh.read(2))[0]
        if length < 2:
            return None
        if marker == 0xE1:
            turned = exif_orientation(fh.read(length - 2)) in (5, 6, 7, 8) or turned
        elif 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            h, w = struct.unpack(">HH", fh.read(5)[1:5])
            return (h, w) if turned else (w, h)
        else:
            fh.seek(length - 2, 1)


def exif_orientation(body):
    if not body.startswith(b"Exif\0\0"):
        return None
    tiff = body[6:]
    order = {b"II": "<", b"MM": ">"}.get(tiff[:2])
    if not order:
        return None
    try:
        at = struct.unpack(order + "I", tiff[4:8])[0]
        for k in range(struct.unpack(order + "H", tiff[at:at + 2])[0]):
            entry = at + 2 + 12 * k
            if struct.unpack(order + "H", tiff[entry:entry + 2])[0] == 0x0112:
                return struct.unpack(order + "H", tiff[entry + 8:entry + 10])[0]
    except struct.error:
        pass
    return None


def svg_size(data):
    tag = RE_SVG_TAG.search(data)
    if not tag:
        return None
    tag = tag.group(0).decode("utf-8", "replace")
    size = []
    for name in ("width", "height"):
        m = re.search(r"(?<![\w:-])%s\s*=\s*[\"']([^\"']*)[\"']" % name, tag)
        length = RE_SVG_LENGTH.match(m.group(1)) if m else None
        if not length:
            return None
        size.append(int(round(float(length.group(1)) * SVG_UNITS[length.group(2)])))
    return tuple(size) if all(size) else None


def pick(source, pattern, what):
    m = re.search(pattern, source, re.S | re.M)
    if not m:
        sys.exit("build.py: index.html has no %s" % what)
    return m.group(0)


def rebase(chunk, root):
    def fix(m):
        url = m.group(2)
        if url.startswith("#"):
            url = root + "index.html" + url
        elif url and not re.match(r"^(?:[A-Za-z][A-Za-z0-9+.-]*:|/)", url):
            url = root + url
        return m.group(1) + url + m.group(3)
    return re.sub(r'(\s(?:href|src)=")([^"]*)(")', fix, chunk)


# Every page is written twice: as itself, and as its twin with the lights the
# other way round (Storage.html and Storage.flip.html). The switch in the
# header (class "switch") links each to the other, and a twin's links to pages lead
# to their twins, so the lights stay as they are set from page to page,
# without a script.
FLIP = ".flip.html"


def flip_name(name):
    return re.sub(r"\.html$", "", name) + FLIP


def write_page(rel, page, pages):
    """Writes the page at rel (a path in the site) and its twin; pages are all the pages' paths."""
    name = posixpath.basename(rel)
    twin = posixpath.join(posixpath.dirname(rel), flip_name(name))
    for path, text in ((rel, set_switch(page, flip_name(name))), (twin, flipped(page, rel, pages))):
        dst = os.path.join(OUT, path)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with open(dst, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(text)


def set_switch(page, target):
    """Points the header's switches at target, a page in the same folder, and keeps their #part."""
    path = esc_attr(quote(target, safe="/"))

    def switch(m):
        return re.sub(r'(\shref=")[^"#]*', lambda h: h.group(1) + path, m.group(0), count=1)

    def header(m):
        return re.sub(r'<a\b[^>]*\bclass="switch"[^>]*>', switch, m.group(0))
    return re.sub(r'<header\b[^>]*\bid="header".*?</header>', header, page, count=1, flags=re.S)


def flipped(page, rel, pages):
    """The twin of the page at rel."""
    here = posixpath.dirname(rel)

    def fix(m):
        url = m.group(2)
        path, rest = re.match(r"^([^?#]*)(.*)$", url, re.S).groups()
        if (path.endswith(".html") and not re.match(r"^(?:[A-Za-z][A-Za-z0-9+.-]*:|/)", url)
                and posixpath.normpath(posixpath.join(here, unquote(path))) in pages):
            url = re.sub(r"\.html$", "", path) + FLIP + rest
        return m.group(1) + url + m.group(3)

    def mark(m):
        tag = m.group(0)
        if re.search(r'\sclass="', tag):
            return re.sub(r'(\sclass=")', r"\1flip ", tag, count=1)
        return tag[:-1] + ' class="flip">'

    page = re.sub(r'(\shref=")([^"]*)(")', fix, page)
    page = set_switch(page, posixpath.basename(rel))
    page = re.sub(r"<html\b[^>]*>", mark, page, count=1)
    # one address for search engines: the page's own
    return page.replace("</head>", '<meta name="robots" content="noindex">\n</head>', 1)


def indent_html(fragment, pad):
    out, raw = [], False
    for line in fragment.split("\n"):
        out.append(line if raw or not line else pad + line)
        low = line.lower()
        opened = max(low.rfind("<pre"), low.rfind("<textarea"))
        closed = max(low.rfind("</pre>"), low.rfind("</textarea>"))
        if opened > closed:
            raw = True
        elif closed > opened:
            raw = False
    return "\n".join(out)


class Site(object):
    def __init__(self, index):
        self.index = index
        self.html_tag = pick(index, r"<html\b[^>]*>", "<html> tag")
        head = pick(index, r"<head\b[^>]*>.*?</head>", "<head>")
        self.head = head[head.index(">") + 1:-len("</head>")]
        self.header = pick(index, r'^[ \t]*<header\b[^>]*\bid="header".*?</header>', '<header id="header">')
        self.footer = pick(index, r'^[ \t]*<footer\b[^>]*\bid="footer".*?</footer>', '<footer id="footer">')
        self.life = pick(index, r'^[ \t]*<div\b[^>]*\bclass="life".*?</div>', '<div class="life">')
        self.marbles = pick(index, r'^[ \t]*<div\b[^>]*\bclass="marbles".*?</div>', '<div class="marbles">')
        title = re.search(r"<title>(.*?)</title>", index, re.S)
        self.name = title.group(1).split("::")[0].strip() if title else ""
        author = re.search(r'<meta name="author" content="([^"]*)"', index)
        self.author = author.group(1).strip() if author else ""
        about = re.search(r'<meta name="description" content="([^"]*)"', index)
        self.about = about.group(1).strip() if about else ""
        lang = re.search(r'\slang="([^"]*)"', self.html_tag)
        self.lang = lang.group(1) if lang else ""
        # Ids used by index.html and by the post template below, so that
        # headings in a post never take one of them.
        self.ids = set(re.findall(r'\sid="([^"]+)"', index)) | {"print", "contents", "contents-label"}

    def page(self, post, prev, nxt, recent):
        root = "../" * len(post.dirs)
        head = rebase(self.head, root)
        title = "%s :: %s" % (self.name, post.text) if self.name else post.text
        head = re.sub(r"<title>.*?</title>", lambda m: "<title>%s</title>" % esc(title), head, flags=re.S)
        head = re.sub(r'(<meta name="description" content=")[^"]*(")',
                      lambda m: m.group(1) + esc_attr(post.description) + m.group(2), head)
        html_tag = self.html_tag
        if post.lang:
            html_tag = re.sub(r'lang="[^"]*"', lambda m: 'lang="%s"' % esc_attr(post.lang), html_tag)

        crumbs, path = ['<a href="%sindex.html#home">Home</a>' % root], []
        for part in post.dirs:
            path.append(part)
            crumbs.append('<a href="%sindex.html#%s">%s</a>' % (
                root, esc_attr(quote(folder_id(path), safe="/")), esc(part)))
        crumbs.append(esc(post.file))

        facts = []
        if post.date:
            facts.append(("Posted on", time_tag(post.date)))
        facts.append(("Length", words(post)))
        facts = "\n".join("          <div><dt>%s</dt> <dd>%s</dd></div>" % fact for fact in facts)

        # Only the home page has an archive to keep open.
        header = re.sub(r'\n[^\n]*#archive" class="switch"[^\n]*', "", self.header)
        header = re.sub(r"\n\s*<!--.*?-->", "", header, flags=re.S)

        def listed(posts):
            return "\n".join("        " + post_row(p, link(post, p), here=p is post) for p in posts)

        # Side by side in the archive; by age when the dates allow it.
        before, after = "Previous", "Next"
        if all(p is None or (p.date and post.date) for p in (prev, nxt)) and (
                (prev.date if prev else post.date) or date.min) >= (post.date or date.min) >= (
                (nxt.date if nxt else post.date) or date.min):
            before, after = "Newer", "Older"
        more = "".join(section(label, '<ul class="rows">\n%s\n      </ul>' % listed([p]))
                       for label, p in ((before, prev), (after, nxt)) if p)
        if more:
            more = '\n    <nav class="pager" aria-label="More posts">%s\n    </nav>\n' % more
        if recent:
            more += section("Recent posts", '<ul class="rows">\n%s\n      </ul>' % listed(recent))
        if more:
            more = '\n    <div class="side">\n%s\n\n    </div>\n' % more
        feed = ('\n          <li><a class="feed" href="%s" title="Subscribe to my posts">RSS feed</a></li>'
                % (root + FEED)) if URL else ""

        return """<!DOCTYPE html>
{html}
<head>{head}</head>
<body>

<a class="skip" href="#content">Skip to the content</a>

<p class="print-note" id="print"><strong>Print preview.</strong> Press Ctrl+P/&#8984;P to print my post. <a href="#">Back to the post</a></p>

<div id="page">

{header}

  <main id="content" tabindex="-1">

    <div class="desk">

    <article class="post sheet">

      <header class="post-head">
        <p class="crumbs"><span>{crumbs}</span></p>
        <h2>{title}</h2>
        <dl>
{facts}
        </dl>
        <ul class="tools">
          <li class="printer"><a href="#print" title="Print this post">Print</a></li>
          <li class="markdown"><a href="{source}" download title="Download this post as Markdown">Markdown</a></li>{feed}
        </ul>
      </header>
{toc}
      <div class="text">

{body}

      </div>

    </article>
{more}
    </div>

  </main>

{life}

{footer}

</div>

{marbles}

</body>
</html>
""".format(html=html_tag, head=head, header=rebase(header, root), facts=facts,
           crumbs=" / ".join(crumbs), title=post.html, source=esc_attr(quote(post.file)),
           body=indent_html(post.body, "        "), toc=toc_html(post.headings), more=more, feed=feed,
           life=self.life, footer=rebase(self.footer, root), marbles=self.marbles)


# Every list on the site is made of the same row, and style.css lays its cells out:
#   key (a date) | item (the link) | size (words, kB or host)
# with the note under the item. A row with an icon has the icon first, and its
# date under the size.
def row(item, key="", size="", note="", cls=""):
    cells = [("key", key), ("size", size), ("note", note)]
    cells = ['<span class="%s">%s</span>' % (name, text) if text else "" for name, text in cells]
    return "<li%s>%s</li>" % (' class="%s"' % cls if cls else "",
                              " ".join(c for c in [cells[0], item, cells[1], cells[2]] if c))


def words(post):
    return "%s word%s" % ("{:,}".format(post.words), "" if post.words == 1 else "s")


def post_row(post, href, here=False):
    if here:
        item = '<strong class="item">%s</strong>' % esc(post.text)
    else:
        item = '<a class="item" href="%s">%s</a>' % (esc_attr(href), esc(post.text))
    return row(item, time_tag(post.date) if post.date else "undated", words(post), esc(post.description),
               "post here" if here else "post")


def section(label, body, attr=""):
    return "\n    <section%s>\n      <h2>%s</h2>\n      %s\n    </section>" % (attr, label, body)


def toc_html(headings):
    # The two top heading levels of a post, if there are at least two entries.
    if not headings:
        return ""
    top = min(level for level, _, _ in headings)
    items = [(level > top and k > 0, hid, text)
             for k, (level, hid, text) in enumerate(headings) if level <= top + 1]
    if len(items) < 2:
        return ""
    lines = ["        " + row('<a class="item" href="#%s">%s</a>' % (esc_attr(hid), esc(text)),
                              cls="sub" if sub else "") for sub, hid, text in items]
    # The label is no heading: the text's own headings belong to the post's title.
    return """
    <section id="contents" aria-labelledby="contents-label">
      <p class="label" id="contents-label">Contents</p>
      <ol class="rows">
%s
      </ol>
    </section>
""" % "\n".join(lines)


def front_html(posts, opening, pad):
    lines = [pad + "  " + post_row(p, quote(p.out, safe="/")) for p in posts]
    return "\n".join([opening] + lines + [pad + "</ul>"])


def link_rows(index):
    # Fills in the rows of the links that index.html lists by hand. A file
    # gets the month in its name (..._12_2026.pdf) and its size, a site its
    # host, and the feed this site's.
    def cells(url, blind):
        if url == FEED:
            return "", esc(URL.partition("://")[2].strip("/")), ""
        if re.match(r"^https?://", url, re.I):
            address = re.sub(r"^https?://(?:www\.)?", "", unquote(url), flags=re.I).rstrip("/")
            host, _, rest = address.partition("/")
            if re.search(r"\.(?:com|org|net|edu)$", host):
                host = ".".join(host.split(".")[-2:])
            # "wiki/File:Some_picture_-_WGA4865.jpg" is noted as "Some picture"
            rest = rest.rpartition(":")[2].replace("_", " ")
            rest = re.sub(r"(?: - [A-Z]+\d+)?\.(?:jpe?g|png|gif|svg|webp)$", "", rest, flags=re.I)
            return "", esc(host), "" if blind else esc(rest)
        if re.match(r"^(?:[A-Za-z][A-Za-z0-9+.-]*:|//|#)", url):
            return "", "", ""
        path = os.path.join(ROOT, unquote(re.sub(r"[?#].*", "", url, flags=re.S)).lstrip("/"))
        if not os.path.isfile(path):
            warn("index.html links to %s, which is not there" % url)
            return "", "", ""
        name = os.path.basename(path)
        when = re.search(r"_(0[1-9]|1[0-2])_([0-9]{4})\.", name)
        key = '<time datetime="%s-%s">%s %s</time>' % (
            when.group(2), when.group(1), MONTHS[int(when.group(1)) - 1], when.group(2)) if when else ""
        size = "%s %d kB" % (os.path.splitext(name)[1][1:].upper(), max(1, round(os.path.getsize(path) / 1000)))
        return key, size, esc(name)

    def fix(m):
        attrs, label = m.group(2), m.group(3)
        url = re.search(r'\shref="([^"]*)"', attrs)
        if not url:
            return m.group(0)
        cls = re.search(r'\sclass="([^"]*)"', m.group(1))
        cls = cls.group(1) if cls else ""
        own = re.search(r'\sclass="([^"]*)"', attrs)
        attrs = re.sub(r'\sclass="[^"]*"', "", attrs)
        a = '<a class="%s"%s>%s</a>' % (" ".join(["item"] + (own.group(1).split() if own else [])), attrs, label)
        key, size, note = cells(html.unescape(url.group(1)), "blind" in cls.split())
        return row(a, key, size, note, cls)

    def rows(m):
        return re.sub(r"<li\b([^>]*)>\s*<a\b([^>]*)>(.*?)</a>\s*</li>", fix, m.group(0), flags=re.S)
    return re.sub(r'<ul\b[^>]*\bclass="(?:[^"]*\s)?rows(?:\s[^"]*)?"[^>]*>.*?</ul>', rows, index, flags=re.S)


def resolve(base, url):
    # Like urljoin(), which stops the build with a ValueError when a post has a
    # malformed address in it, such as "https://[x".
    if not url or re.match(r"[A-Za-z][A-Za-z0-9+.-]*:", url):
        return url or base
    host, path, query, fragment = re.match(
        r"(//[^/?#]*)?([^?#]*)(\?[^#]*)?(#.*)?", url, re.S).groups("")
    scheme, _, rest = base.partition("://")
    home, _, here = rest.partition("/")
    if not host:
        if not path:
            path = "/" + here
        elif not path.startswith("/"):
            path = "/" + here.rpartition("/")[0] + "/" + path if "/" in here else "/" + path
        host = "//" + home
    parts = []
    names = path.split("/")
    for k, name in enumerate(names):
        last = k == len(names) - 1
        if name == "..":
            if len(parts) > 1:
                parts.pop()
        elif name != ".":
            parts.append(name)
            continue
        if last:
            parts.append("")
    return scheme + ":" + host + "/".join(parts) + (query if query != "?" else "") + (
        fragment if fragment != "#" else "")


def absolute(fragment, base):
    # A feed reader shows a post away from its page, so every address in
    # it has to be a full one.
    def attr(m):
        return m.group(1) + esc_attr(resolve(base, html.unescape(m.group(2)))) + m.group(3)

    def tag(m):
        return re.sub(r'(\s(?:href|src)=")([^"]*)(")', attr, m.group(0))

    return re.sub(r"<[A-Za-z][^<>]*>", tag, fragment)


def feed_xml(site, posts):
    # An RSS feed with the whole text of the newest posts. They carry no time of
    # day, so every time is midnight; a post without a date has none.
    def tag(name, text):
        return "<%s>%s</%s>" % (name, esc(text), name)

    home = URL.rstrip("/") + "/"
    out = ['<?xml version="1.0" encoding="utf-8"?>',
           '<?xml-stylesheet type="text/css" href="assets/css/feed.css"?>',
           '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"'
           ' xmlns:content="http://purl.org/rss/1.0/modules/content/">',
           "<channel>",
           "  " + tag("title", html.unescape(site.name)),
           "  " + tag("link", home),
           "  " + tag("description", html.unescape(site.about))]
    if site.lang:
        out.append("  " + tag("language", site.lang))
    out.append('  <atom:link rel="self" type="application/rss+xml" href="%s"/>' % esc_attr(home + FEED))
    for p in posts:
        url = home + quote(p.out, safe="/")
        text = absolute(p.body, url)
        if p.lang:
            text = '<div lang="%s">\n%s\n</div>' % (esc_attr(p.lang), text)
        cells = [("title", p.text), ("link", url), ("guid", url)]
        if p.date:
            when = datetime(p.date.year, p.date.month, p.date.day, tzinfo=timezone.utc)
            cells.append(("pubDate", format_datetime(when)))
        # Both of these are HTML to a feed reader, so the summary, which is
        # plain text, is escaped once more.
        cells += [("description", esc(p.summary)), ("content:encoded", text)]
        out += ["  <item>"] + ["    " + tag(*cell) for cell in cells] + ["  </item>"]
    out += ["</channel>", "</rss>"]
    return RE_NOT_XML.sub("", "\n".join(out)) + "\n"


def folder_id(parts):
    return re.sub(r"\s+", "-", "/".join(parts)) + "/"


def link(here, there):
    rel = os.path.relpath(there.out, os.path.dirname(here.out) or ".").replace(os.sep, "/")
    return quote(rel, safe="/")


def closing_ul(text, i, what):
    depth = 1
    for m in re.compile(r"<(/?)ul\b[^>]*>", re.I).finditer(text, i):
        depth += -1 if m.group(1) else 1
        if not depth:
            return m.end()
    sys.exit('build.py: the <ul class="%s"> in index.html is never closed' % what)


def list_slots(index, name):
    pattern = r'<ul\b[^>]*\bclass="(?:[^"]*\s)?%s(?:\s[^"]*)?"[^>]*>' % name
    return list(re.finditer(pattern, index))


def fill(index, name, make):
    # Swaps every <ul class="name">...</ul> in index.html for make(opening
    # tag, indentation), keeping the opening tag as the author wrote it.
    out, at = [], 0
    for m in list_slots(index, name):
        if m.start() < at:
            continue
        end = closing_ul(index, m.end(), name)
        pad = index[index.rfind("\n", 0, m.start()) + 1:m.start()]
        out += [index[at:m.start()], make(m.group(0), "" if pad.strip() else pad)]
        at = end
    return "".join(out) + index[at:]


def tree_html(top, opening, pad):
    # Folders inside folders, each a row that opens and closes the rows under it.
    lines = [opening]

    def folder(f, p):
        n = f.count()
        lines.append('%s<li id="%s">' % (p, esc_attr(folder_id(f.path.split("/")))))
        lines.append('%s  <details open>' % p)
        lines.append('%s    <summary><span class="folder">%s</span> <span class="size">%d post%s</span></summary>' % (
            p, esc(f.path), n, "" if n == 1 else "s"))
        if f.posts:
            lines.append('%s    <ul class="rows">' % p)
            for post in f.sorted_posts():
                lines.append("%s      %s" % (p, post_row(post, quote(post.out, safe="/"))))
            lines.append("%s    </ul>" % p)
        for sub in f.sorted_folders():
            lines.append('%s    <ul class="tree">' % p)
            folder(sub, p + "      ")
            lines.append("%s    </ul>" % p)
        lines.append("%s  </details>" % p)
        lines.append("%s</li>" % p)

    for f in top.sorted_folders():
        folder(f, pad + "  ")
    lines.append(pad + "</ul>")
    return "\n".join(lines)


def warn(message):
    print("build.py: warning: " + message, file=sys.stderr)


def skipped(name, at_root, is_dir):
    if name.startswith("."):
        return True
    if name.startswith("_"):
        return not (at_root and not is_dir and name in CLOUDFLARE)
    if at_root:
        if name in TOOLING:
            return True
        if not is_dir and (name.endswith((".py", ".exs")) or name.lower().endswith(MARKDOWN)):
            return True
    return False


def nfc(name):
    return unicodedata.normalize("NFC", name)


def copy(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copyfile(src, dst)
    shutil.copymode(src, dst)
    st = os.stat(src)
    os.utime(dst, ns=(st.st_atime_ns, st.st_mtime_ns))


def embed_pictures(css, folder):
    # Writes the small pictures that the stylesheet css names into it; folder is
    # where its addresses start from. As files they would come after a page's
    # first frame, and the icons would pop in whenever a page is opened.
    def embed(m):
        path = os.path.join(folder, unquote(m.group(2)))
        kind = PICTURES.get(os.path.splitext(path)[1].lower())
        if not kind or not os.path.isfile(path) or os.path.getsize(path) > EMBED:
            return m.group(0)
        with open(path, "rb") as fh:
            return 'url("data:%s,%s")' % (kind, quote(fh.read(), safe=" /:=,;-"))

    with open(css, encoding="utf-8") as fh:
        text = fh.read()
    with open(css, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(RE_CSS_URL.sub(embed, text))


def main():
    sys.setrecursionlimit(10000)
    index_path = os.path.join(ROOT, "index.html")
    if not os.path.isfile(index_path):
        sys.exit("build.py: no index.html next to build.py")
    index = open(index_path, encoding="utf-8").read()
    if not list_slots(index, "tree"):
        sys.exit('build.py: index.html needs <ul class="tree"></ul> where the file tree goes')
    site = Site(index)

    if os.path.islink(OUT) or os.path.isfile(OUT):
        os.remove(OUT)
    elif os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)

    sources = []
    for here, dirs, files in os.walk(ROOT):
        rel_dir = nfc(os.path.relpath(here, ROOT).replace(os.sep, "/"))
        at_root = rel_dir == "."
        dirs[:] = sorted((d for d in dirs if not skipped(d, at_root, True)), key=nfc)
        for raw in sorted(files, key=lambda f: (os.path.splitext(nfc(f))[0], not f.endswith(".md"), nfc(f))):
            name = nfc(raw)
            if skipped(name, at_root, False):
                continue
            rel = name if at_root else rel_dir + "/" + name
            src = os.path.join(here, raw)
            if name.lower().endswith(MARKDOWN):
                sources.append((src, rel))
            else:
                dst = os.path.join(OUT, rel)
                copy(src, dst)
                if name.endswith(".css"):
                    embed_pictures(dst, here)

    top, seen, drafts = Folder("", ""), {}, []
    for src, rel in sources:
        try:
            post = read_post(src, rel, site.ids)
        except Exception as e:
            sys.exit("build.py: could not read %s: %s" % (rel, e))
        if post is None:
            drafts.append(rel)
            continue
        if post.out in seen:
            warn("%s and %s both become %s; keeping the first" % (seen[post.out], rel, post.out))
            continue
        seen[post.out] = rel
        # The source goes out too, for the "Download as Markdown" link.
        copy(src, os.path.join(OUT, rel))
        f = top
        for part in post.dirs:
            if part not in f.folders:
                f.folders[part] = Folder(part, (f.path + "/" if f.path else "") + part)
            f = f.folders[part]
        f.posts.append(post)

    posts = list(top.walk())
    names = Names(posts, drafts)
    for post in posts:
        names.resolve(post)
    newest = sorted((p for p in posts if p.date),
                    key=lambda p: (-p.date.toordinal(), natural(p.text)))
    undated = sorted((p for p in posts if not p.date), key=lambda p: natural(p.text))
    recent = newest[:RECENT]
    front = (newest + undated)[:FRONT]
    pages = set(["index.html"] + [post.out for post in posts])
    for k, post in enumerate(posts):
        prev = posts[k - 1] if k else None
        nxt = posts[k + 1] if k + 1 < len(posts) else None
        write_page(post.out, site.page(post, prev, nxt, recent), pages)

    if posts:
        index = fill(index, "tree", lambda opening, pad: tree_html(top, opening, pad))
    if front:
        index = fill(index, "latest", lambda opening, pad: front_html(front, opening, pad))
    index = link_rows(index)
    write_page("index.html", index, pages)
    if URL:
        with open(os.path.join(OUT, FEED), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(feed_xml(site, (newest + undated)[:FEED_POSTS]))
    elif 'href="%s"' % FEED in index:
        warn("index.html links to %s, but URL is empty, so no feed was written" % FEED)

    folders = sum(1 for _ in iter_folders(top)) - 1
    print("build.py: %d post%s in %d folder%s -> %s/" % (
        len(posts), "" if len(posts) == 1 else "s", folders, "" if folders == 1 else "s", OUT_NAME))


def iter_folders(f):
    yield f
    for sub in f.folders.values():
        for g in iter_folders(sub):
            yield g


if __name__ == "__main__":
    main()
