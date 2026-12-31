<img src=".github/logo.png" alt="TimeSink logo: a pocket watch whose face is swirling down a drain" width="160" align="right">

# TimeSink

**Where does your playtime actually go?** TimeSink keeps count for World of Warcraft: Forever, starting with the thing you never think about: all those 5 second cast bars on quest objects.

Type `/ts` to see your stats.

## What it tracks

- **Quest looting:** every cast bar you finish on a quest object or item. How many were 5 seconds, 3 seconds or 2.5 seconds, for which quest, on which object, and in which zone.
- **Flight paths:** time in the air, every route, what they cost, and how much of it you spent AFK.
- **What you were doing:** fighting, traveling, eating and drinking, town chores, looting, flying, professions, being dead, loading screens and everything else. Each second counts once, so it adds up to your playtime.
- **Deaths:** how many, where, and how long you spent waiting to release and running back.
- **Quests completed:** your playtime from accepting each one to turning it in, and its XP per hour.
- **Professions:** gathering, fishing and crafting casts.
- **AFK time,** on flights and off.
- **Where you spend your time:** by zone, by level, solo or in a group, and in dungeons, raids, cities or out in the world.
- **Pace by level:** kills, quests, loots, flights and deaths per hour at every level.

Everything is in one window with sections you can open and close. Click a character to see their stats, or see all your characters together. Two checkboxes leave out what you did at max level or in a group.

## Commands

| Command | What it does |
| --- | --- |
| `/ts` or `/timesink` | Open or close your stats |
| `/ts log` | List recent casts, and whether each one counts as quest looting |
| `/ts include 2`, `/ts ignore 2` | Correct number 2 in that list |
| `/ts reset` | Erase the stats of the character you're playing |

## Good to know

- Tracking starts when you install it. The game doesn't tell addons what you did before.
- Only cast bars that finish count. Instant loots and cancelled casts don't.
- A cast counts as quest looting if you loot a quest item or an objective moves right after it. From then on, that object always counts.
- The game hides some things from addons. AFK time isn't measured in dungeons, raids and PvP. Kills in a group are listed as Group Kills, because the game doesn't say who made them.
- Mounts count as "Mounted". Travel forms count as "On Foot".

## Installing by hand

Put a folder named `TimeSink` with these files in `World of Warcraft\_forever_\Interface\AddOns`, then restart the game.

## Problems and ideas

Please [open an issue](https://github.com/joshniec/timesink/issues). For errors, type `/console scriptErrors 1`, make it happen again, and include the first few lines.

## For developers

`Tracking.lua` watches the game and stores what happens. `Stats.lua` adds it up and draws the window. The tests run both in a simulated client:

```
pip install lupa
python tests/run.py
```

To release a version, update `## Version` in `TimeSink.toc` and `CHANGELOG.md`, then publish a GitHub release with that version as its tag.

## AI disclosure

TimeSink was made with AI. I came up with the idea, decided what it should do and play with it myself. The code, tests, logo and most of this page were created with Claude, Anthropic's AI assistant.

## License

[MIT](LICENSE)
