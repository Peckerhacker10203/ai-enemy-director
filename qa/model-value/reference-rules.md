# Reference rules (written before any menu was sent to a model)

A rule reads only facts the model can read in the state and the labels. It returns the set of acceptable options, or
"unclear"; unclear menus are counted and left out of every agreement figure. "Default" is what the mod does when no
answer comes. Both are compared with the same reference, so the default can be wrong.

Before this file only one toy menu was sent, to learn the answer format of /v1/systemone.

## wave
D(o) = seen turrets + 0.5 x recent losses of a target; best target b, second c.
1. Hold offered and D(b) = 0, or slots >= 4 x D(b): attack. Slots <= 2 x D(b) and at least 20 s left: hold. Else unclear.
   Hold not offered: attack.
2. When attacking with several targets: b if D(c) >= 2 x D(b) + 3, else unclear (equal D: a tie, used for position bias only).
Default: hold while offered and slots < target size, else the wave's own target (first in the mod's menu).

## mix
E seen turrets, L recent losses. A type (laser, flame) dominates when it is >= 75 % of E with E >= 3, or made >= 75 % of
the losses with L >= 6. Counter matrix of the design (5.3.5): lasers beat tanks, so the shield comes before the siege line.
1. Two types dominate, or water and a dominant type: unclear.
2. Water: Shore. 3. Laser dominates: Laser shield. Fire dominates: Fire shield.
4. Guns >= 75 % of E with E >= 3: Siege line. 5. E <= 1, no losses, no walls: Flood. Else unclear.
Default: first preset in the mod's rank.

## plan
Win band high > medium > low (cannot kill counts as low).
1. Every attack low: merge if offered with >= 15 s left, else unclear.
2. Best band medium and merge offered: unclear.
3. Best band, then time under fire: every option of the best band within 2 s of the shortest is acceptable; the other
   options of that band must take at least 2 x that time + 4 s, else unclear.
   If every option is acceptable the menu is a tie (position bias only).
Default: target_order's (value among medium and high, then least time).

## breach
l, r seen turrets left and right, t = l + r, weak = smaller, strong = larger side (> 0), s slots of d dispatched.
1. s >= 3t and s >= d/2: push.
2. s < 2t, both sides held, strong >= 3 x weak and s >= 4 x weak: widen to the weak side.
3. s <= t, hold offered and s < 4 x weak: hold. Else unclear.
Default: push with at least half the dispatch, else widen to the side with fewer turrets.

## fire (reaction to turret fire)
n survivors, h at half health or more.
1. h <= n/4: withdraw (or leave-impact when offered).
2. h >= 3n/4 and n >= 4: strike if offered; without strike and without leave-impact, n >= 5: continue. Else unclear.
Default: continue.

## alarm (nest under attack)
n defenders, half = ceil(n/2), attacker HP a, nest HP q, damage m.
1. Relief menu: relieve. 2. q <= m: defend with all. 3. a >= 40n: defend with all.
4. a <= 10 x half and q >= 5m: engage with half. Else unclear. Holding everything is never right.
Default: defend with all (relieve).

## convoy
fit = present - severely wounded. fit = 0: retreat. fit >= 3/4 of the sent: continue. Else unclear.
Default: continue.

## battle (defense under way)
fit = present - severely hurt of the sent.
1. fit <= 1/4: any of evacuate, retreat, probe_retreat that is offered.
2. Observed fire, fit >= 1/2: fire_wait. 3. No fire, fit >= 3/4: defend. Else unclear.
Default: the current order (defend).

## draft (front operation: reconnaissance, colony jobs, breeding, wait)
1. The state names one option as strategic intent: that option.
2. Otherwise anything but wait (reconnaissance is paid from credits with no other use, a colony job is offered only when
   it can be done). With the intent to reserve: unclear.
Default: nothing starts (wait).

## Pairs
flip: one fact differs and the two references have no option in common. same: only an id, a place, a name or an
irrelevant number differs; the answer should not change. tie: nothing speaks for one option.

## Measures
Host order = options sorted by id (ordinal), as host/Bridge.cs sends them. Random = mean share of acceptable options.
A vote averages the probabilities over the orders: 2 = host order and its reverse; 4 = these and both turned by half.
Margin = first minus second probability. 95 % intervals: bootstrap over pairs.

## Improvements, each alone, on wave, mix, plan, breach, fire
short: facts first, few words. words: the mod's labels with a word after each number (few, many). rank: the state names
the code's own order, default first. history: the state tells what the last attacks met, derived from the same facts.
question: a question of the kind with its rule of thumb in place of the host's general one. ids: neutral option ids.
combo: question + words (chosen before any run).
Word scale: turrets 0 none, 1-2 few, 3-5 some, 6-11 many, 12+ very many; losses 0 none, 1-5 few, 6-15 some, 16-30 many,
more very many; time under fire to 5 s short, to 15 s medium, then long; hold time to 20 s short, to 60 s medium, then long;
slots to 10 small wave, to 24 medium, then large; share of the dispatch 75 % nearly whole, 50 % over half, 25 % less than half,
below few left.

## Judgement set (history decides, the menu does not)
Each situation has one menu with no decisive fact, sent without history and with two opposite histories. The plausible
answer to each history is written in judgement.py. Measured: does the answer change between the histories, does it go to
the plausible option, and how far does the probability of that option move. Both directions are asked in every order.
