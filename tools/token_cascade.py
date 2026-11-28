#!/usr/bin/env python3
"""Classic design tokens for one kind of document, resolved across files.

token_diff.py pairs each Nova value with a classic value from the same file and
context. That misses tokens whose classic value comes from another file. An
example is --text-color: Nova sets it in tokens-shared's foundation-nova layer,
and classic takes it from tokens-platform (chrome) or tokens-brand (content).
token_diff.py also can't tell which files a document really loads: chrome
windows load tokens-shared + tokens-platform, in-content pages tokens-shared +
tokens-brand.

So for every token that a Nova gate touches in the given files, this emits the
whole classic cascade of that token: every non-Nova declaration from those files,
including the classic prefers-contrast/forced-colors branches, so they keep
working. Declarations are ordered as the author cascade would order them (layer,
then file, then source order). Each selector is wrapped in :where(), so in the user
sheet, where everything is !important, source order alone picks the winner.
Hand-written overrides elsewhere (any real specificity) still beat these.

Usage: token_cascade.py full_a.css full_b.css ...   (in load order) -> CSS on stdout
"""
import importlib.util, os, re, sys

spec = importlib.util.spec_from_file_location(
    'token_diff', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'token_diff.py'))
td = importlib.util.module_from_spec(spec)
spec.loader.exec_module(td)

LAYER_RE = re.compile(r'^@layer\s+([\w-]+)$')


def layer_order(srcs):
    for s in srcs:
        m = re.search(r'^@layer\s+([^;{]+);', s, re.M)
        if m:
            return [x.strip() for x in m.group(1).split(',')]
    return []


def nova(ctx):
    return any(td.is_nova_gate(x) or re.search(r'tokens-[\w-]*-nova\b', x) for x in ctx)


def selector(ctx, prop):
    """Selector for an emitted declaration, with the theme-safety rules of token_diff."""
    sel = ', '.join(x.strip() for x in ctx[0].split(',') if ':host' not in x) or ':root'
    if prop in td.LWT_SCOPED and 'lwtheme' not in sel:
        sel = td.NOTHEME
    if prop in td.THEMED:
        sel = f'{sel}:not([style*="{prop}:"])'
    return f':where({sel})'


def media(ctx):
    """Plain media conditions, without layers and without the Nova gate either way."""
    out = []
    for x in ctx[1:]:
        if x.startswith('@layer') or td.is_nova_gate(x):
            continue
        out.append(x)
    return tuple(out)


def layer(ctx):
    for x in ctx:
        m = LAYER_RE.match(x)
        if m:
            return m.group(1)
    return None


def main(paths):
    srcs = [open(p, encoding='utf-8').read() for p in paths]
    order = layer_order(srcs)
    rank = {name: i for i, name in enumerate(order)}

    decls = []  # (layer rank, file index, source index, ctx, prop, value)
    touched = set()
    for fi, src in enumerate(srcs):
        for si, (ctx, p, v) in enumerate(td.parse(src)):
            if not p.startswith('--'):
                continue
            if nova(ctx):
                touched.add(p)
                continue
            lay = layer(ctx)
            decls.append((rank.get(lay, len(order)), fi, si, ctx, p, v))

    touched -= td.SIZING
    keep = sorted((d for d in decls if d[4] in touched), key=lambda d: d[:3])

    # group consecutive declarations sharing a selector + media path
    groups = []
    for _, _, _, ctx, p, v in keep:
        key = (selector(ctx, p),) + media(ctx)
        if groups and groups[-1][0] == key:
            groups[-1][1].append((p, v))
        else:
            groups.append((key, [(p, v)]))

    print(f'/* {len(touched)} tokens, {len(keep)} classic declarations, from: '
          + ', '.join(os.path.basename(p) for p in paths) + ' */')
    for key, items in groups:
        print(' {\n'.join(key) + ' {')
        for p, v in items:
            print(f'  {p}: {v} !important;')
        print('}' * len(key))
    restored = {d[4] for d in keep}
    if touched - restored:
        print('/* no classic value (Nova-only tokens, left as is): '
              + ', '.join(sorted(touched - restored)) + ' */')


if __name__ == '__main__':
    main(sys.argv[1:])
