"""Release-v3 adds only fixed simple pseudo classes inside strict selector functions."""

from typing import Any

from cssselect2.parser import SelectorError, parse as selectors

from release_v2 import ELEMENTS, PSEUDOS, ReleaseV2

FUNCTIONS = frozenset({"is", "where", "not", "has"})


class ReleaseV3(ReleaseV2):
    gate_version = "release-v3"
    nested_pseudos = True


def nested_pseudo_tokens(prelude: list[Any]) -> list[Any]:
    if not any(t.type == "function" and t.name in FUNCTIONS for t in prelude):
        return []
    pending = [(prelude, False, False, False)]
    found = []
    while pending:
        tokens, nested, relative, inside_has = pending.pop()
        try:
            branches = list(selectors(tokens, forgiving=False, relative=relative))
        except (SelectorError, RecursionError):
            return []
        # The nested parser forgives invalid branches and discards pseudo-elements.
        # Reparse every argument list strictly before trusting any new span.
        if not branches or (nested and any(branch.pseudo_element is not None for branch in branches)):
            return []
        for i, token in enumerate(tokens):
            after_colon = i > 0 and tokens[i - 1] == ":"
            if token.type == "function":
                if not after_colon or token.name not in FUNCTIONS or (token.name == "has" and inside_has):
                    return []
                has = token.name == "has"
                pending.append((token.arguments, True, has, inside_has or has))
            elif token.type == "ident" and after_colon:
                double = i >= 2 and tokens[i - 2] == ":"
                if not double and token.value in PSEUDOS:
                    if nested:
                        found.append(token)
                elif nested or token.value not in (ELEMENTS if double else {"before", "after", "first-line", "first-letter"}):
                    return []
            elif token.type == "[] block":
                fields = [t for t in token.content if t.type != "whitespace"]
                if not fields or fields[0].type != "ident":
                    return []
                if len(fields) != 1 and not (len(fields) == 3 and fields[1] in ("=", "~=", "|=", "^=", "$=", "*=")
                                             and fields[2].type in ("ident", "string")):
                    return []
            elif token.type == "comment":
                return []
    return found
