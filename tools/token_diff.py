#!/usr/bin/env python3
"""For every custom property a *-nova token layer redefines, print the classic
value (same file, same selector, same non-nova layer/media path).
Usage: token_diff.py full_tokens.css [...]  -> CSS on stdout."""
import re, sys
from collections import OrderedDict

def strip_comments(s):
    return re.sub(r'/\*.*?\*/', ' ', s, flags=re.S)

def parse(src):
    """yield (context_tuple, prop, value) for every declaration."""
    s = strip_comments(src)
    stack, buf = [], ''
    for c in s:
        if c == '{':
            stack.append(' '.join(buf.split())); buf = ''
        elif c == '}':
            d = buf.strip()
            if d and ':' in d:
                p, v = d.split(':', 1); yield tuple(stack), p.strip(), ' '.join(v.split())
            if stack: stack.pop()
            buf = ''
        elif c == ';':
            d = buf.strip()
            if d and ':' in d and not d.startswith('@'):
                p, v = d.split(':', 1); yield tuple(stack), p.strip(), ' '.join(v.split())
            buf = ''
        else:
            buf += c

def is_nova_gate(p): return 'browser.nova.enabled' in p
def classic_ctx(ctx):
    out = []
    for p in ctx:
        if is_nova_gate(p): continue
        out.append(re.sub(r'(tokens-[a-z-]+?)-nova\b', r'\1', p))
    return tuple(out)
def emit_ctx(ctx):
    """drop @layer wrappers; keep selector + plain media."""
    return tuple(p for p in ctx if not p.startswith('@layer'))

# accessibility-only branches stay as Firefox ships them
SKIP = re.compile(r'tokens-(forced-colors|prefers-contrast)|^@media \((forced-colors|prefers-contrast)')
# layout tokens: Nova's values are what make the 50px collapsed strip work
# (horizontal-tabs.css hand-sets classic --tab-margin-block for horizontal tabs only)
SIZING = {'--tab-margin-block', '--tab-container-margin-inline-pinned-expanded',
          '--icon-size-xsmall', '--icon-size-small', '--icon-size-large', '--icon-size-xlarge',
          '--info-bar-margin', '--button-gap-split', '--button-padding-inline-small', '--card-gap',
          '--input-search-icon-size'}
# set inline on :root by lightweight themes (ThemeVariableMap / LightweightThemeConsumer)
THEMED = set('''--chrome-content-separator-color --panel-background-color --panel-border-color
--panel-text-color --sidebar-background-color --sidebar-border-color --sidebar-text-color
--tab-background-color-selected --tab-icon-fill-loading --tabpanel-background-color
--tabs-navbar-separator-color --tab-text-color-selected --toolbar-background-color
--toolbarbutton-background-color-active --toolbarbutton-background-color-hover
--toolbarbutton-icon-fill --toolbarbutton-icon-fill-attention --toolbar-field-background-color
--toolbar-field-background-color-focus --toolbar-field-border-color --toolbar-field-border-color-focus
--toolbar-field-text-color --toolbar-field-text-color-focus --toolbarseparator-color --toolbar-text-color
--urlbarview-background-color-selected --urlbarview-text-color-selected'''.split())
# redefined by browser CSS under :root[lwtheme] (a :root !important would beat those)
LWT_SCOPED = set('''--color-accent-attention --focus-outline-color --link-color --link-color-active
--link-color-hover --sidebar-border-color --tab-border-color-selected --tabs-navbar-separator-color
--toolbar-background-color --toolbar-text-color --toolbarbutton-icon-fill-attention
--toolbarbutton-outline-color --toolbox-background-color --toolbox-background-color-inactive
--toolbox-text-color --toolbox-text-color-inactive'''.split())
NOTHEME = ':root:is([theme-in-app], :not([lwtheme]))'
def fix_sel(ctx, prop):
    sel = ', '.join(x.strip() for x in ctx[0].split(',') if ':host' not in x) or ':root'
    if prop in LWT_SCOPED and 'lwtheme' not in sel:
        sel = NOTHEME
    if prop in THEMED:
        # only when the active theme did not set it inline on <html>
        sel = ', '.join(f'{x.strip()}:not([style*="{prop}:"])' for x in sel.split(',')) if not sel.startswith(':root:is(') \
              else f'{sel}:not([style*="{prop}:"])'
    return (sel,) + ctx[1:]
for path in sys.argv[1:]:
    decls = list(parse(open(path, encoding='utf-8').read()))
    classic = {}
    for ctx, p, v in decls:
        if not any(is_nova_gate(x) or '-nova' in x for x in ctx):
            classic[(ctx, p)] = v
    out = OrderedDict()
    novaonly = []
    for ctx, p, v in decls:
        if not p.startswith('--') or not any(is_nova_gate(x) for x in ctx): continue
        if any(SKIP.search(x) for x in ctx): continue
        cc = classic_ctx(ctx)
        if (cc, p) in classic:
            cv = classic[(cc, p)]
            if cv != v and p not in SIZING:
                out.setdefault(fix_sel(emit_ctx(cc), p), []).append((p, cv, v))
        else:
            novaonly.append(p)
    print(f'/* ---- {path.split("/")[-1]} ---- */')
    for ctx, items in out.items():
        print(' {\n'.join(ctx) + ' {')
        for p, cv, v in items:
            print(f'  {p}: {cv} !important; /* nova: {v} */')
        print('}' * len(ctx))
    if novaonly:
        print('/* nova-only tokens (no classic counterpart): ' + ', '.join(sorted(set(novaonly))) + ' */')
    print()
