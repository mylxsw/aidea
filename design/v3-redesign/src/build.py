#!/usr/bin/env python3
"""Inline the prototype sources into one offline HTML file."""
import pathlib
here = pathlib.Path(__file__).parent
logo = (here / 'logo.uri').read_text().strip()
html = (here / 'index.html').read_text()
html = html.replace('__CSS__', (here / 'style.css').read_text())
html = html.replace('__DATA__', (here / 'data.js').read_text())
html = html.replace('__APP__', (here / 'app.js').read_text())
html = html.replace('__LOGO__', logo)
out = here.parent / 'AIdea-V3-Redesign.html'
out.write_text(html)
print(out, len(html))
