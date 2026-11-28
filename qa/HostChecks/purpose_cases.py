"""Score mirrored factory comparisons via the same UDP endpoint used by the map."""
import sys
import time
from pathlib import Path


def run_purpose(send, read, session, mod_zip):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from probe_field_choices import purpose_inputs

    rows = []

    def replay(role, name, variant, state, expected, choices, cohort):
        tick = 100 + len(rows)
        request = f"p{tick}"
        started = time.perf_counter()
        send("observe", session=session, group="front", request=request, generation=1,
             role=role, tick=tick, expires=tick+180, state=state,
             options=[dict(id=key, label=value) for key, value in choices.items()])
        answer = None
        deadline = time.monotonic() + 4
        while answer is None and time.monotonic() < deadline:
            answer = read(deadline)
        assert answer and answer["kind"] == "choice" and answer["request"] == request, (name, answer)
        assert answer["session"] == session and answer["role"] == role and answer["option"] in choices
        rows.append(dict(cohort=cohort, case=name, variant=variant, role=role, state=state, labels=choices,
                         choice=answer["option"], expected=expected, exact=expected==answer["option"],
                         udp_ms=round(1000*(time.perf_counter()-started), 2)))

    for holdout in (False, True):
        for role, name, variant, state, expected, forms, _ in purpose_inputs(holdout, mod_zip):
            if role == "operation":
                labels = forms[0][1]
                replay(role, name, variant, state, expected, labels, "holdout" if holdout else "development")
                if holdout and name == "guarded-none" and variant == 1:
                    # The same visible factories presented under a different assignment.
                    for title, prefix in (("focus", "Strategic intent: Favor " + expected + " if still viable. "),
                                          ("alarm", "Protect this nest from the attacker. ")):
                        replay(role, title, variant, prefix+state, None, labels, "protected")
                    for choice in ("mass:27", "joint:2:12"):
                        replay(role, choice, variant, state, None,
                               {**labels, choice: "Concentrate both groups on the observed flank."}, "protected")
                    replay("tactic", "tactic", variant, state, None, labels, "protected")
    return rows
