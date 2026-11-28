#!/usr/bin/env python3
"""Dump every @media block gated on browser.nova.enabled from a CSS file,
with the chain of enclosing selectors/at-rules, so classic (not-nova) and
Nova values can be compared after the pref and its CSS are gone."""
import re, sys

GATE = 'browser.nova.enabled'

def strip_comments(s):
    return re.sub(r'/\*.*?\*/', lambda m: re.sub(r'[^\n]', ' ', m.group(0)), s, flags=re.S)

def dump(path, label):
    src = open(path, encoding='utf-8').read()
    clean = strip_comments(src)
    lines_at = lambda i: clean.count('\n', 0, i) + 1
    stack = []          # (prelude, start_index)
    out = []
    i, n, seg_start = 0, len(clean), 0
    while i < n:
        c = clean[i]
        if c == '{':
            prelude = ' '.join(clean[seg_start:i].split())
            stack.append((prelude, i))
            seg_start = i + 1
        elif c == '}':
            if stack:
                prelude, start = stack.pop()
                if GATE in prelude and not any(GATE in p for p, _ in stack):
                    ctx = ' >> '.join(p for p, _ in stack) or '(top level)'
                    kind = 'CLASSIC' if re.search(r'not\s*-moz-pref\("browser\.nova', prelude) else 'NOVA'
                    body = src[start + 1:i]
                    out.append(f'/* ==== {kind}  {label}:{lines_at(start)}\n * context: {ctx}\n * gate:    {prelude} */\n{{{body}}}\n')
            seg_start = i + 1
        elif c == ';':
            seg_start = i + 1
        i += 1
    return out

if __name__ == '__main__':
    path, label = sys.argv[1], sys.argv[2]
    blocks = dump(path, label)
    sys.stdout.write(f'/* {label}: {len(blocks)} nova-gated blocks */\n\n' + '\n'.join(blocks))
