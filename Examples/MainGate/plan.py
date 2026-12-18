from random import Random

ARMS = ("manual", "launcher", "autostart")
SCENARIOS = ("startup", "nav", "network", "hang", "tour")
BUDGET = {
    "main_pp": 0.2,
    "cores": 0.01,
    "MB": 2,
    "KB_min": 20,
    "steady_KB_min": 20,
    "hangs": 0,
    "hitches": 0,
    "gaps": 0,
}


def schedule(phase):
    rng = Random(63541)
    for i in range(1, {"pilot": 1, "fidelity": 10, "cost": 30}[phase] + 1):
        scenarios = list(SCENARIOS if phase == "fidelity" else ("tour",))
        rng.shuffle(scenarios)
        for scenario in scenarios:
            arms = list(ARMS)
            if phase != "fidelity":
                arms.append("off")
                if i % 2:
                    arms.append("aa")
            rng.shuffle(arms)
            for arm in arms:
                yield {
                    "id": f"{phase}-{i:02}-{scenario}-{arm}",
                    "phase": phase,
                    "round": i,
                    "scenario": scenario,
                    "arm": arm,
                }


def tables(scenario):
    names = ["os-signpost", "os-signpost-interval", "process-info", "potential-hangs"]
    if scenario == "tour":
        names += ["hitches", "time-profile", "sysmon-process"]
    return names
