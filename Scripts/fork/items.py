"""Resolves stack.tsv against the fork and upstream into the items assemble.sh squashes.

Prints one tab-separated line per step: `item <title> <source> <resolver> <ref>[,<ref>...]`
or `patch <name>`, and notes on stderr. Fetches every ref it names. Run from the fork clone.
"""
import json, os, re, subprocess, sys, urllib.request

UPSTREAM = "open-telemetry/opentelemetry-swift"
FORK = "williazz/opentelemetry-swift"
AUTHOR = "williazz"


def note(msg):
    print(msg, file=sys.stderr)


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()


def api(path):
    req = urllib.request.Request(f"https://api.github.com/{path}", headers={"Accept": "application/vnd.github+json"})
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def fork_branches():
    out = git("ls-remote", "--heads", "origin")
    return {line.split("refs/heads/", 1)[1] for line in out.splitlines() if "refs/heads/" in line}


def is_ancestor(a, b):
    return subprocess.run(["git", "merge-base", "--is-ancestor", a, b]).returncode == 0


def main(stack_path):
    rows = []
    for line in open(stack_path):
        if line.strip() and not line.startswith("#"):
            rows.append(line.rstrip("\n").split("\t"))

    branches = fork_branches()
    prs = {p["number"]: p for p in api(f"repos/{UPSTREAM}/pulls?state=open&per_page=100")
           if p["user"]["login"] == AUTHOR and not p["draft"]}
    issues = api(f"search/issues?q=repo:{UPSTREAM}+is:issue+is:open+author:{AUTHOR}&per_page=100")["items"]

    known_prs = {int(r[1]) for r in rows if r[0] == "pr"}
    known_branches = {r[1] for r in rows if r[0] in ("branch", "fold")}
    pr_branches = {p["head"]["ref"] for p in prs.values() if p["head"]["repo"]["full_name"] == FORK}

    linked = {}
    for issue in issues:
        for path in re.findall(rf"github\.com/{FORK}/(?:tree|commits)/([^\s)\]>\"'#?]+)", issue.get("body") or ""):
            parts = path.split("/")
            for n in range(len(parts), 0, -1):
                name = "/".join(parts[:n])
                if name in branches:
                    linked.setdefault(name, issue)
                    break
    for name, issue in linked.items():
        if name not in known_branches and name not in pr_branches:
            note(f"issue #{issue['number']} links fork branch {name}; adding it")

    folds = {}
    for r in rows:
        if r[0] == "fold" and r[1] in branches:
            folds.setdefault(r[2], []).append((r[1], r[3] if len(r) > 3 else "-"))

    steps = []
    last_pr = max((i for i, r in enumerate(rows) if r[0] == "pr"), default=-1)
    last_branch = max(i for i, r in enumerate(rows) if r[0] in ("branch", "fold"))
    extra_prs = [n for n in sorted(prs) if n not in known_prs]
    extra_branches = [b for b in linked if b not in known_branches and b not in pr_branches]

    def add_extra_prs():
        for n in extra_prs:
            note(f"#{n} is a new williazz PR upstream; adding it")
            p = prs[n]
            steps.append(pr_item(p, f"{p['title']} (#{n})", "-", "-"))

    if last_pr < 0:
        add_extra_prs()
    for i, r in enumerate(rows):
        kind = r[0]
        if kind == "pr":
            n = int(r[1])
            if n in prs:
                steps.append(pr_item(prs[n], r[2], r[3], r[4]))
            else:
                note(f"#{n} is no longer an open williazz PR upstream; dropped")
        elif kind == "branch":
            name = r[1]
            if name not in branches:
                note(f"fork branch {name} is gone; dropped")
                continue
            head = f"origin/{name}"
            pin = r[5] if len(r) > 5 and r[5] != "-" else ""
            if pin:
                if not is_ancestor(pin, head):
                    sys.exit(f"{name}: pin {pin} is not an ancestor of its head {git('rev-parse', head)}")
                if git("rev-parse", pin) != git("rev-parse", head):
                    note(f"{name} is pinned at {pin[:8]}; its head is {git('rev-parse', head)[:8]}")
                head = "refs/fork-pins/" + name
                git("update-ref", head, pin)
            refs = [head] + [f"origin/{f}" for f, _ in folds.get(name, [])]
            for f, _ in folds.get(name, []):
                note(f"folding {f} into {name}")
            source = "fork-only, " + " and ".join(
                f"branch {x.split('/', 1)[1] if x.startswith('origin/') else name} at {git('rev-parse', x)}" for x in refs)
            refspec = [refs[0]] + [f"origin/{f}:{res}" for f, res in folds.get(name, [])]
            base = r[4] if len(r) > 4 and r[4] != "-" else ""
            if re.fullmatch(r"[0-9a-f]{7,40}", base):
                if not is_ancestor(base, refs[0]):
                    sys.exit(f"{name}: its base commit {base} is not in the branch")
                refspec[0] = f"{refspec[0]}^{base}"
                source += f", on top of {git('rev-parse', '--short=8', base)}"
            elif base:
                if base not in branches:
                    sys.exit(f"{name}: its base branch {base} is gone")
                refspec[0] = f"{refspec[0]}^origin/{base}"
                source += f", on top of {base}"
            steps.append(("item", r[2], source, r[3], ",".join(refspec)))
        elif kind == "patch":
            steps.append(("patch", r[1]))
        if i == last_pr:
            add_extra_prs()
        if i == last_branch:
            for name in extra_branches:
                issue = linked[name]
                source = f"fork-only, linked from upstream issue #{issue['number']}, branch {name} at {git('rev-parse', 'origin/' + name)}"
                steps.append(("item", f"{issue['title']} (fork, #{issue['number']})", source, "-", f"origin/{name}"))

    for step in steps:
        print("\t".join(step))


def pr_item(p, title, resolver, pin):
    n, head = p["number"], p["head"]
    if head["repo"]["full_name"] == FORK:
        ref, label = f"origin/{head['ref']}", f"branch {head['ref']}"
    else:
        ref, label = f"refs/remotes/upstream/pr/{n}", f"pull/{n}/head"
        git("fetch", "-q", "upstream", f"+pull/{n}/head:{ref}")
    sha = git("rev-parse", ref)
    if sha != head["sha"]:
        sys.exit(f"#{n}: {ref} is {sha}, but the PR head is {head['sha']}; fetch origin and retry")
    if pin != "-":
        if not is_ancestor(pin, sha):
            sys.exit(f"#{n}: pin {pin} is not an ancestor of the PR head {sha}")
        if pin != sha:
            note(f"#{n} is pinned at {pin[:8]}; its head is {sha[:8]}")
        pinned = f"refs/fork-pins/pr-{n}"
        git("update-ref", pinned, pin)
        ref, sha = pinned, pin
    return ("item", title, f"upstream {UPSTREAM}#{n}, {label} at {sha}", resolver, ref)


if __name__ == "__main__":
    main(sys.argv[1])
