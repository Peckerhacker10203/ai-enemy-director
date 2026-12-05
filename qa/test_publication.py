"""Check the changelog, the documents and the portal texts, and the script that fills their figures.

MeasuredFigures fails until qa/war_figures.py --fill and docs/publication/draw_figures.py have put the figures
of the last test series in. Everything else must pass at any time.
"""
from pathlib import Path
import re
import unittest

import war_figures as figures

ROOT = Path(__file__).resolve().parents[1]
GALLERY = ROOT / 'docs/publication/gallery'
DOCUMENTS = [path for path in figures.TEXTS if path.suffix == '.md'] + [ROOT / 'runtime/README.md']
PROJECT = 'https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/'
LINK = re.compile(r'\]\(([^)\s]+)\)|\bsrc="([^"]+)"')
# What the last test series writes.
MEASURED = {figures.RESULTS, figures.BREAKTHROUGH, GALLERY / 'comparison.png', GALLERY / 'breakthrough.png'}

# The order of the game, https://lua-api.factorio.com/latest/auxiliary/changelog-format.html
CATEGORIES = ['Major Features', 'Features', 'Minor Features', 'Graphics', 'Sounds', 'Optimizations', 'Balancing',
              'Combat Balancing', 'Circuit Network', 'Changes', 'Bugfixes', 'Modding', 'Scripting', 'Gui', 'Control',
              'Translation', 'Debug', 'Ease of use', 'Info', 'Locale', 'Compatibility']
WIDTH, LINES = 100, 2


def sections(text):
    """The sections of a changelog, as {version: lines}. The lines end without CR."""
    parts = text.replace('\r\n', '\n').split('-' * 99 + '\n')
    return {part.partition('\n')[0].removeprefix('Version: '): part.splitlines() for part in parts[1:]}


def faults(lines):
    """What is wrong with a section of the changelog: the format of the game, and bullets that are short to read."""
    found, seen, categories, length = [], set(), [], None
    if not re.fullmatch(r'Version: \d+\.\d+\.\d+', lines[0]) or not re.fullmatch(r'Date: \d{4}-\d\d-\d\d', lines[1]):
        found.append('The section does not begin with its version and date')
    for line in lines[2:]:
        if '\t' in line or line != line.rstrip() or len(line) > WIDTH:
            found.append(f'Tab, space at the end or more than {WIDTH} characters: {line}')
        if category := re.fullmatch(r'  (\S.*):', line):
            if length == 0:
                found.append(f'Empty category: {categories[-1]}')
            categories.append(category[1])
            seen, length = set(), 0
        elif re.match(r'    - \S', line) and categories:
            length = 1
        elif re.match(r' {6}\S', line) and length:
            length += 1
            if length == LINES + 1:
                found.append(f'A bullet of more than {LINES} lines: {line}')
        else:
            found.append(f'Neither a category, nor a bullet, nor aligned under the text of one: {line}')
        # The game drops a line that its category already has.
        if line in seen:
            found.append(f'Twice in its category: {line}')
        seen.add(line)
    if not length:
        found.append('The section ends without a bullet')
    if categories != [name for name in CATEGORIES if name in categories]:
        found.append(f'Unknown, repeated or unsorted categories: {categories}')
    return found


def anchors(path):
    """The anchors GitHub gives the headings of a document."""
    titles = re.findall(r'^#+ (.+)$', path.read_text(encoding='utf-8'), re.M)
    return {re.sub(r'[^\w\- ]', '', title.lower()).replace(' ', '-') for title in titles}


def targets(path):
    """The files of the repository that a document links: (link, file, anchor)."""
    for match in LINK.finditer(path.read_text(encoding='utf-8')):
        link = match[1] or match[2]
        inside = link.removeprefix(PROJECT)
        if inside == link and re.match(r'\w+:', link):
            continue
        name, _, anchor = inside.partition('#')
        start = ROOT if inside != link else path.parent
        yield link, (start / name).resolve() if name else path, anchor


class ChangelogTests(unittest.TestCase):
    def setUp(self):
        self.raw = (ROOT / 'mod/changelog.txt').read_bytes()
        self.sections = sections(self.raw.decode('utf-8'))

    def test_every_line_ends_with_crlf(self):
        self.assertEqual(self.raw.count(b'\n'), self.raw.count(b'\r\n'))
        self.assertTrue(self.raw.endswith(b'\r\n'))

    def test_the_sections_of_this_release_are_short_and_well_formed(self):
        for version in ('0.30.21', '0.30.20'):
            with self.subTest(version):
                self.assertEqual(faults(self.sections[version]), [])

    def test_both_editions_say_the_same(self):
        one, other = ('\n'.join(self.sections[v]).replace(v, 'VERSION') for v in ('0.30.21', '0.30.20'))
        self.assertEqual(one, other)

    def test_the_check_finds_what_is_wrong(self):
        good = ['Version: 1.2.3', 'Date: 2026-12-04', '  Features:', '    - Scouts that', '      go home.', '  Changes:', '    - Waves.']
        self.assertEqual(faults(good), [])
        for at, line in ((0, 'Version: 1.2'), (1, 'Date: today'), (2, '  Wonders:'), (2, '  Info:'), (3, '   - Scouts.'),
                         (4, '     go home.'), (4, '    go home.'), (4, '      go home. '), (4, '\tgo home.'),
                         (4, '      ' + 'x' * 95), (4, '    - Scouts that'), (6, '      Waves.')):
            with self.subTest(line):
                self.assertTrue(faults(good[:at] + [line] + good[at+1:]))
        self.assertTrue(faults(good[:5] + ['      Again.'] + good[5:]), 'a bullet of three lines')
        self.assertTrue(faults(good[:6]), 'a category without a bullet at the end')
        self.assertTrue(faults(good[:3] + good[5:]), 'a category without a bullet')


class DocumentTests(unittest.TestCase):
    def test_every_link_leads_to_a_file_and_a_heading(self):
        for path in DOCUMENTS:
            for link, file, anchor in targets(path):
                with self.subTest(path.name, link=link):
                    self.assertTrue(file.exists() or file in MEASURED)
                    if anchor:
                        self.assertIn(anchor, anchors(file))

    def test_the_readme_shows_every_image_once_with_a_caption(self):
        text = (ROOT / 'README.md').read_text(encoding='utf-8')
        shown = re.findall(r'^!\[[^\]]+\]\(docs/publication/gallery/([\w-]+\.png)\)\n\*[^*\n]+\*$', text, re.M)
        images = {path.name for path in GALLERY.glob('*.png')} | {path.name for path in MEASURED if path.suffix == '.png'}
        self.assertEqual(sorted(shown), sorted(images))
        self.assertEqual(text.count('.png'), len(images) + 1, 'the images and the emblem')

    def test_the_summary_fits_the_portal(self):
        text = (ROOT / 'docs/publication/Portal-description.md').read_text(encoding='utf-8')
        summary = text.partition('<!-- SUMMARY -->')[2].partition('<!-- DESCRIPTION -->')[0].strip()
        self.assertTrue(0 < len(summary) <= 500, len(summary))

    def test_the_portal_texts_need_nothing_beside_them(self):
        for name in ('Portal-description.md', 'Portal-FAQ.md'):
            for link in LINK.findall((ROOT / 'docs/publication' / name).read_text(encoding='utf-8')):
                with self.subTest(name, link=link):
                    self.assertTrue(link[0].startswith('https://'))


class FigureTests(unittest.TestCase):
    def test_fill_leaves_a_marker_without_a_value(self):
        self.assertEqual(figures.fill('[[runs]] runs, [[cost]]', dict(runs='50')), '50 runs, [[cost]]')

    def test_the_direction_needs_an_interval_without_zero(self):
        words = 'more', 'same', 'less'
        self.assertEqual(figures.direction(dict(lower=.1, upper=.4), *words), 'more')
        self.assertEqual(figures.direction(dict(lower=-.1, upper=.4), *words), 'same')
        self.assertEqual(figures.direction(dict(lower=-.4, upper=-.1), *words), 'less')

    def test_a_gain_is_written_with_its_bounds(self):
        self.assertEqual(figures.gain(dict(gain=.5, lower=-.1, upper=float('inf'))),
                         '+50% (\N{MINUS SIGN}10% to more than nothing)')

    def test_the_course_counts_what_fell_up_to_each_tick(self):
        place = dict(x=0, y=0, half=10)
        run = dict(seed=1, places=[place], values={'lab': 8, 'stone-wall': 5}, inside=dict(value=16),
                   losses=[[10, 'lab', 1, 1, 0], [15, 'stone-wall', 2, 2, 0], [30, 'lab', 3, 3, 0], [30, 'lab', 40, 3, 0]])
        quiet = dict(run, seed=2, inside=dict(value=0), losses=[])
        self.assertEqual(figures.course({1: run, 2: quiet}, 40, 20), [0, 4, 8])
        with self.assertRaisesRegex(ValueError, 'do not add up'):
            figures.lost_inside(dict(run, inside=dict(value=8)))

    def test_the_seeds_of_two_arms_do_not_wait_for_the_third(self):
        row = lambda seed: dict(engine_sha256='e', scene_sha256='s', ticks=1, start_world_sha256=seed, run=seed)
        runs = {('2.0', arm): {seed: row(seed) for seed in range(first, 6)} for arm, first in (('base', 0), ('alone', 1), ('model', 3))}
        self.assertEqual([seed for _, seed in figures.common(runs)[1]['base']], [3, 4, 5])
        chosen = figures.common(runs, ('base', 'alone'))[1]
        self.assertEqual({arm: [seed for _, seed in rows] for arm, rows in chosen.items()}, dict(base=[1, 2, 3, 4, 5], alone=[1, 2, 3, 4, 5]))


class MeasuredFigures(unittest.TestCase):
    """The one part that fails until the last test series is in the texts and images."""

    maxDiff = None

    def test_no_marker_is_left(self):
        left = {path.name: sorted(set(figures.MARKER.findall(path.read_text(encoding='utf-8')))) for path in figures.TEXTS}
        self.assertEqual({name: marks for name, marks in left.items() if marks}, {})

    def test_the_measured_images_are_there(self):
        self.assertEqual([path.name for path in sorted(MEASURED) if not path.is_file()], [])


if __name__ == '__main__':
    unittest.main()
