# Discworld Vitals

Vitals panel for Discworld MUD, with:

- HP / GP / burden bars
- XP, XP/hr, and XP/hr over time chart
- realtime shielding indicators (EFF / CCC / BUG / MS / TPA)

Additionally this plugin provides skill-, stat-, and xp-aware goal
tracking for your characters. Enter /goals to get started, or /skill
&lt;skill&gt; to inspect a single skill's level, bonus, and the stats that
feed it — add an optional number (e.g. /skill ma.sp.of 550) to see what
level a target bonus needs and what bonus a target level gives, with a
one-click "add goal" for either.

Both /skill and /goals take stat modifiers for planning around buffs you
don't have on right now: /skill ma.sp.of 550 +2i, /goals +3c, or several
at once (+2i+3c, +2i -1d). c/d/i/s/w move Con/Dex/Int/Str/Wis from the
base stats /stats-refresh last saw, and everything is recomputed as if
you had them: bonuses, levels needed and XP costs, each shown with its
change from the unmodified figure. Modifiers only apply to that command.

Goal and target costs know your guild's primary skills, which your guild
teaches up to level 300 more cheaply than any player can: below 300 a
primary is priced at the guild rate, and /skill marks it "primary". The
plugin works them out from the guild and specialisation Discworld reports
over GMCP (every guild, specialisation, order and priesthood is covered).
/primaries lists them with your current levels and how many are still
below 300. Use /primaries add &lt;skill&gt; or /primaries rm &lt;skill&gt; when
the list is wrong or incomplete (a fool's two chosen primaries, say), and
/primaries reset to go back to the guild's list.

/char puts a character on one screen: their guild level (the average of
their primaries) and how much it's gone up in the last 30 days, the last
year and since the skill history starts; their lifetime xp split by skill
tree, with every skill priced along the cheapest path (the guild for a
primary below 300, then an optimal teacher); how their skills spread
across level bands; their age and lifetime xp per hour of age; and xp per
hour online over the last week, month, year and all time. Click a tree, or
type /char magic or /char ma.sp, to break it down further, and /char
&lt;character&gt; for an alt. Age comes from typing `score` in game. Between
`score`s it's carried forward by your time online. /char backpopulate finds
each character's latest `score` in this world's logs.

It also keeps a history of your skill increases — TMs, advances, and
teaching alike. Whenever you type `hskills` in game, every line it prints
is recorded with its exact time. Increases `hskills` never showed (a
session that ended before you typed it) are inferred from what changed
between /skills-refresh runs and dated as a range ("Oct 2–4"). Browse it
with /skill-history (or /sh; last week, every skill), /skill-history all,
/skill-history &lt;skill&gt;, or a whole branch like /skill-history fi.ra,
with windows like 3d, 2w, 6m, today or all; /skill also lists a skill's ten most recent increases. Run
/skill-history backpopulate once to import every `hskills` you've typed
before from this world's Mallard logs. Each increase is filed under the
character who was logged in at the time (from the GMCP char.info Mallard
logged with it), so one run fills in every character that has played through
the world. It needs Mallard's plugin log search and the "Search this world's
log history" permission; running it again only adds what's missing.

It also tracks how much xp each character earns per day. /xp shows the
last week, one row a day: xp earned, the xp value of the day's TMs, the
total of those two, time online, xp per hour online, and xp spent
(Discworld's xp is unspent xp, so advancing at your guild is counted
separately rather than wiping out the day's earnings), with a total row and
your best day. A TM is valued at what the same level would have cost from
an optimal teacher, or at the guild rate for one of your primaries below
level 300; TMs are told apart from paid advances in your skill
history by whether an xp drop of the right size paid for them. The total is
what xp/hr and your best day are based on. Language
skills sit outside the xp system, so their levels aren't counted as TMs. Try /xp today (hour by hour), /xp 2w, /xp 6m or /xp all, and
/xp &lt;character&gt; for an alt. The XP card on the panel shows today's
total so far; click it for the breakdown. Run /xp backpopulate
once to rebuild earlier days from this world's Mallard logs — it replays
the GMCP char.vitals readings Mallard logged, for every character that's
played through the world, and only fills hours that aren't already
recorded. Run it again after updating, even if you already have: it also
picks up past xp drops, which the TMs column needs to spot paid advances.

To share how it's going, /xp say tells the room what you've earned in the
last hour (e.g. "412k xp in the last hour."), and /xp gsay says it on the
group channel. Add session or today for xp since you connected or since
midnight, with time online and xp/hr: "1.24M xp this session (2h 14m, 553k
xp/hr)." Add total to include the value of your TMs, as in the /xp total
column: /xp say today total says "3.36M xp incl. TMs today (5h 40m, 593k
xp/hr)." The same options are under Say XP and Group say XP when you
right-click the panel.

## A note on cross-plugin events

This plugin has an optional dependency on
[discworld-magic](https://github.com/wizardquack/mallardx-discworld-magic)
for receiving shielding event data. If you don't have it, no harm
done, but if you, Vitals will automatically subscribe to realtime
shielding events from the Magic plugin.

Vitals also **emits** `net.mallard.discworld.gp.full` (payload
`{ subject = "self", gp, maxgp }`) the moment your GP refills to
maximum, so peer plugins can react — e.g. resume casting. It fires once
on each refill to full (edge-triggered on the not-full → full
transition), the complement of the inbound
`net.mallard.discworld.gp.zero` event Vitals subscribes to.

## Credit

Many thanks to Quow and Oki, whose work on similar plugins was
invaluable in designing and building this one.
