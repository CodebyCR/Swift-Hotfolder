#!/usr/bin/env python3
"""Draws the figures of the DocC catalog, each in a light and a dark version.

    python3 scripts/make_docc_figures.py

Writes Sources/Hotfolder/Hotfolder.docc/Resources/<name>.svg and <name>~dark.svg.
DocC picks the dark one in dark mode. Edit the drawings here, not the SVG files.
"""

from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "Sources/Hotfolder/Hotfolder.docc/Resources"

THEMES = {
    "": {"ink": "#0b0b10", "soft": "#57504a", "accent": "#c2500a", "fill": "#fff4ec"},
    "~dark": {"ink": "#f4ece6", "soft": "#b5a79c", "accent": "#ff9a55", "fill": "#2b170b"},
}

FONT = "-apple-system, BlinkMacSystemFont, Helvetica, Arial, sans-serif"


def esc(text):
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class Drawing:
    """A small SVG builder; colors are names from the theme."""

    def __init__(self, width, height, label, scale=2):
        self.width, self.height, self.label, self.scale = width, height, label, scale
        self.parts = []

    def add(self, svg):
        self.parts.append(svg)

    def box(self, x, y, w, h, text="", stroke="ink", stroke_opacity=1, fill="none", fill_opacity=1,
            dash=False, text_color="ink", size=11.5, radius=3, width=1):
        dash_attr = ' stroke-dasharray="4 3"' if dash else ""
        fill_value = "none" if fill == "none" else "{" + fill + "}"
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" fill="{fill_value}" '
                 f'fill-opacity="{fill_opacity}" stroke="{{{stroke}}}" stroke-opacity="{stroke_opacity}" '
                 f'stroke-width="{width}"{dash_attr}/>')
        if text:
            self.text(x + w / 2, y + h / 2 + 4, text, anchor="middle", color=text_color, size=size)

    def text(self, x, y, text, anchor="start", color="ink", size=11.5, weight=None, opacity=1):
        weight_attr = f' font-weight="{weight}"' if weight else ""
        self.add(f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-size="{size}" fill="{{{color}}}" '
                 f'fill-opacity="{opacity}"{weight_attr}>{esc(text)}</text>')

    def path(self, d, color="ink", opacity=1, arrow=False, dash=False, width=1, fill="none"):
        marker = f' marker-end="url(#arrow-{color})"' if arrow else ""
        dash_attr = ' stroke-dasharray="3 3"' if dash else ""
        fill_attr = "none" if fill == "none" else f"{{{fill}}}"
        self.add(f'<path d="{d}" fill="{fill_attr}" stroke="{{{color}}}" stroke-opacity="{opacity}" '
                 f'stroke-width="{width}"{dash_attr}{marker}/>')

    def render(self, theme):
        markers = "".join(
            f'<marker id="arrow-{name}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" '
            f'markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="{{{name}}}"/></marker>'
            for name in ("ink", "accent", "soft")
        )
        body = "".join(self.parts)
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.width} {self.height}" '
               f'width="{self.width * self.scale}" height="{self.height * self.scale}" '
               f'font-family="{FONT}" role="img" aria-label="{esc(self.label)}">'
               f'<title>{esc(self.label)}</title><defs>{markers}</defs>{body}</svg>\n')
        for name, value in theme.items():
            svg = svg.replace("{" + name + "}", value)
        return svg


# MARK: - Use cases


def dot(d, x, y, color="ink", hollow=False, r=5, opacity=1):
    fill = "none" if hollow else "{" + color + "}"
    d.add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}" fill-opacity="{opacity}" stroke="{{{color}}}" '
          f'stroke-opacity="{opacity}"/>')


def folder(d, x, y, w, h, text="", color="ink", fill="none"):
    """A folder with a tab; the label is centered."""
    fill_attr = 'fill="none"' if fill == "none" else f'fill="{{{fill}}}" fill-opacity="0.15"'
    d.add(f'<path d="M{x} {y + 3}a3 3 0 0 1 3 -3h{w * 0.3}l6 7h{w * 0.7 - 12}a3 3 0 0 1 3 3v{h - 13}a3 3 0 0 1 -3 3'
          f'h-{w - 6}a3 3 0 0 1 -3 -3z" {fill_attr} stroke="{{{color}}}"/>')
    if text:
        d.text(x + w / 2, y + h / 2 + 8, text, anchor="middle", color=color)


def page(d, x, y, text="", color="ink"):
    d.add(f'<path d="M{x} {y}h22l8 8v26h-30z" fill="{{{color}}}" fill-opacity="0.08" stroke="{{{color}}}"/>')
    d.add(f'<path d="M{x + 22} {y}v8h8" fill="none" stroke="{{{color}}}"/>')
    if text:
        d.text(x + 15, y + 48, text, anchor="middle", size=11, color=color)


def import_folder():
    d = Drawing(340, 130, "Timeline of one file: it is created, then written without a report, then modified when it "
                          "is closed. A batch follows two quiet seconds after each.")
    d.path("M14 46H330", opacity=0.5)
    d.box(36, 40, 150, 12, fill="ink", fill_opacity=0.1, stroke_opacity=0.35)
    d.text(111, 26, "being written", anchor="middle", size=11, opacity=0.75)
    dot(d, 36, 46)
    d.text(36, 26, "created", anchor="middle")
    dot(d, 186, 46)
    d.text(186, 26, "modified", anchor="middle")
    d.text(186, 12, "closed", anchor="middle", size=11, opacity=0.75)
    for x, label, color in [(106, "batch: not complete", "ink"), (256, "batch: import", "accent")]:
        d.path(f"M{x} 52V82", color=color, arrow=True, width=1.5 if color == "accent" else 1)
        d.box(x - 58, 86, 116, 24, label, stroke=color, stroke_opacity=1 if color == "accent" else 0.5,
              fill=color, fill_opacity=0.15 if color == "accent" else 0, text_color=color)
    d.text(14, 126, "each batch after a quiet time", size=11, opacity=0.75)
    return d


def refresh_once():
    d = Drawing(340, 130, "Many changes in a row, then a quiet second, then one list with all of them and one "
                          "refresh.")
    d.path("M14 46H330", opacity=0.5)
    for i in range(14):
        dot(d, 24 + i * 10 + (i % 3) * 2, 46, r=3.5, opacity=0.7)
    d.text(90, 28, "200 changes", anchor="middle")
    d.path("M166 60H246", color="soft")
    d.path("M166 56V64M246 56V64", color="soft")
    d.text(206, 76, "quiet for 1 s", anchor="middle", size=11, color="soft")
    d.path("M252 40V26", color="accent", width=1.5)
    dot(d, 252, 46, color="accent", r=6)
    d.text(252, 20, "one list", anchor="middle", color="accent")
    d.path("M258 52C276 60 282 70 282 82", color="accent", width=1.5, arrow=True)
    d.box(236, 86, 92, 24, "refresh once", stroke="accent", fill="accent", fill_opacity=0.15, text_color="accent")
    d.text(14, 126, "atMost limits the wait", size=11, opacity=0.75)
    return d


def short_lived():
    d = Drawing(340, 130, "A temporary file is created and deleted within the interval and is not reported; "
                          "another file stays and is reported after the interval.")
    for y, name in [(36, "save.tmp"), (86, "report.pdf")]:
        d.text(14, y + 4, name, weight=600)
        d.path(f"M88 {y}H256", opacity=0.4)
        dot(d, 100, y)
        d.text(100, y - 12, "created", anchor="middle", size=11)
    dot(d, 150, 36, hollow=True)
    d.text(150, 24, "deleted", anchor="middle", size=11)
    d.path("M210 18V104", color="accent", dash=True)
    d.text(210, 12, "interval over", anchor="middle", size=11, color="accent")
    d.text(264, 40, "nothing", opacity=0.6)
    d.text(264, 90, "created", color="accent", weight=600)
    d.text(14, 126, "one interval per file", size=11, opacity=0.75)
    return d


def other_program():
    d = Drawing(340, 130, "Another program saves config.json in a folder; the Hotfolder reports it and the app reads "
                          "the file again.")
    d.box(14, 34, 76, 46, "", stroke_opacity=0.6, radius=5)
    d.text(52, 54, "another", anchor="middle")
    d.text(52, 69, "program", anchor="middle")
    folder(d, 128, 20, 92, 74)
    page(d, 159, 34, "config.json")
    d.box(258, 34, 70, 46, "your app", stroke="accent", fill="accent", fill_opacity=0.15, text_color="accent",
          radius=5)
    d.path("M90 57H124", arrow=True)
    d.text(107, 50, "saves", anchor="middle", size=11)
    d.path("M220 57H254", color="accent", width=1.5, arrow=True)
    d.path("M293 80C293 112 200 118 180 98", dash=True, arrow=True)
    d.text(262, 118, "reads it again", size=11, opacity=0.75)
    d.text(14, 126, "other files are filtered out", size=11, opacity=0.75)
    return d


def several_folders():
    d = Drawing(340, 130, "A project moves from folder A to folder B; the deletion in A and the creation in B arrive "
                          "in one list.")
    folder(d, 14, 14, 84, 40, "A")
    folder(d, 14, 70, 84, 40, "B")
    d.path("M98 34C128 34 128 90 102 90", dash=True, arrow=True)
    d.text(126, 66, "move", size=11)
    d.path("M98 26C150 26 160 44 192 48", color="accent", width=1.5, arrow=True)
    d.path("M98 102C150 102 160 82 192 78", color="accent", width=1.5, arrow=True)
    d.box(196, 36, 132, 54, "", stroke="accent", fill="accent", fill_opacity=0.15, radius=5)
    d.text(208, 58, "deleted  A/Project")
    d.text(208, 77, "created  B/Project")
    d.text(262, 26, "one list", anchor="middle", color="accent")
    return d


def come_and_go():
    d = Drawing(340, 130, "Two folders report without interruption while a third one is added and removed again.")
    for row, name in enumerate(["Documents", "Music", "USB disk"]):
        y = 26 + row * 34
        third = row == 2
        d.text(14, y + 4, name, weight=600, color="accent" if third else "ink")
        d.path(f"M{150 if third else 88} {y}H{260 if third else 330}", color="accent" if third else "ink",
               width=1.5 if third else 1, opacity=1 if third else 0.5)
        for k in range(8):
            x = 100 + k * 30 + row * 7
            if not third or 155 < x < 255:
                dot(d, x, y, r=3.5, color="accent" if third else "ink", opacity=1 if third else 0.7)
    for x, label in [(150, "add"), (260, "remove")]:
        d.path(f"M{x} 16V104", color="accent", dash=True)
        d.text(x, 118, label, anchor="middle", color="accent")
    return d


def service():
    d = Drawing(340, 130, "A JSON file configures the service; the service watches the folder incoming and writes its "
                          "results to the folder outgoing.")
    folder(d, 14, 56, 84, 44, "incoming")
    d.box(134, 54, 76, 48, "service", stroke="accent", fill="accent", fill_opacity=0.15, text_color="accent",
          radius=5)
    folder(d, 246, 56, 84, 44, "outgoing")
    d.path("M98 80H130", color="accent", width=1.5, arrow=True)
    d.path("M210 80H242", arrow=True)
    d.box(120, 10, 104, 22, "watcher.json", stroke_opacity=0.6)
    d.path("M172 32V50", dash=True, arrow=True)
    d.text(14, 126, "results go to another folder", size=11, opacity=0.75)
    return d


# MARK: - Overview


def architecture():
    d = Drawing(1000, 400, "The operating system reports to one event source per Hotfolder inside the watcher. From "
                           "there the changes go through an optional debouncer to the Hotfolder, which is read one by "
                           "one, in batches, or together with others.", scale=1)
    for x, label in [(20, "Settings and system"), (230, "Watcher"), (640, "Folder"), (806, "What your app reads")]:
        d.text(x, 22, label, size=12, color="soft")

    # The system APIs.
    for y, api, system in [(128, "FSEvents", "macOS"), (194, "inotify", "Linux, Android"),
                           (260, "ReadDirectoryChangesW", "Windows")]:
        d.box(20, y, 170, 54, stroke_opacity=0.45, radius=5)
        d.text(34, y + 23, api, size=11.5, weight=600)
        d.text(34, y + 41, system, size=12)
    d.path("M190 155C208 155 212 170 212 221M190 287C208 287 212 272 212 221M190 221H212", opacity=0.55)

    # The watcher with one lane per Hotfolder.
    d.box(230, 34, 380, 350, stroke="accent", dash=True, width=1.5, radius=8)
    d.text(248, 60, "HotfolderWatcher", size=13.5, weight=600)
    d.text(248, 79, "one for the app: add, remove, start, stop", size=12)
    d.box(20, 44, 170, 54, radius=5)
    d.text(34, 67, "WatcherConfig", size=13.5, weight=600)
    d.text(34, 85, "in code or from JSON", size=12)
    d.path("M190 68H226", arrow=True)
    for y in (108, 236):
        d.path(f"M212 221C222 221 222 {y + 42} 244 {y + 42}", opacity=0.55, arrow=True)
        d.box(248, y, 156, 84, fill="fill", radius=5)
        d.text(262, y + 25, "Event source", size=13.5, weight=600)
        d.text(262, y + 46, "pushed, not polled", size=12)
        d.text(262, y + 64, "can skip hidden files", size=12)
        d.path(f"M404 {y + 42}H436", arrow=True)
        d.box(440, y, 154, 84, fill="fill", radius=5, dash=True)
        d.text(454, y + 25, "Debouncer", size=13.5, weight=600)
        d.text(454, y + 46, "optional", size=12)
        d.text(454, y + 64, "merges per item", size=12)
        d.path(f"M594 {y + 42}H636", arrow=True)
    d.text(248, 218, "one pair per Hotfolder: adding one leaves the others alone", color="accent", size=12)
    d.text(248, 350, "Nested Hotfolders: the inner one gets the change", size=11.5, opacity=0.8)
    d.text(248, 367, "(on Windows both do)", size=11.5, opacity=0.8)

    # The Hotfolders and their readers.
    for y, name in [(108, "~/Inbox"), (236, "~/Archive")]:
        d.box(640, y, 116, 84, stroke="accent", fill="accent", fill_opacity=0.12, width=1.5, radius=5)
        d.text(654, y + 38, "Hotfolder", size=13.5, weight=600)
        d.text(654, y + 58, name, size=12)
    readers = [(84, "changes", "every change at once"),
               (184, "changes(in:settlingFor:)", "several folders, one list"),
               (284, "changes(settlingFor:)", "one list once it is quiet")]
    for y, name, note in readers:
        d.box(806, y, 180, 60, radius=5)
        d.text(818, y + 26, name, size=12.5, weight=600)
        d.text(818, y + 45, note, size=12)
    d.path("M756 138C782 138 780 114 802 114", arrow=True)
    d.path("M756 162C782 162 780 204 802 204", arrow=True)
    d.path("M756 266C782 266 780 224 802 224", arrow=True)
    d.path("M756 290C782 290 780 314 802 314", arrow=True)
    d.text(640, 367, "Every reader gets every change. A Hotfolder can have many.", size=11.5, opacity=0.8)
    return d


FIGURES = {
    "architecture": architecture,
    "usecase-import": import_folder,
    "usecase-refresh": refresh_once,
    "usecase-shortlived": short_lived,
    "usecase-otherprogram": other_program,
    "usecase-severalfolders": several_folders,
    "usecase-comeandgo": come_and_go,
    "usecase-service": service,
}

if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for name, draw in FIGURES.items():
        drawing = draw()
        for suffix, theme in THEMES.items():
            (OUT / f"{name}{suffix}.svg").write_text(drawing.render(theme))
    print(f"Wrote {len(FIGURES) * len(THEMES)} files to {OUT}")
