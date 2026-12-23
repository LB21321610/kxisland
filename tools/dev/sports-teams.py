#!/usr/bin/env python3
"""Writes ClaudeIsland/sports-tencent.json: which Tencent Sports column holds
which league, and which of its team numbers is which ESPN team.

Nobody publishes that second list, so it is worked out from this season's
finished games: same league, same start, same score is the same game, so its two
teams are the same teams. Every pair must agree, else it is reported and left
out. Run again after promotions (August) or when a league is added to COLUMNS.

usage: sports-teams.py [first day, 2026-08-01]     about two minutes
"""
import json, sys, urllib.request
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from pathlib import Path

OUT = Path(__file__).resolve().parents[2] / "upstream/boring.notch/boringNotch/ClaudeIsland/sports-tencent.json"
ESPN = "https://site.web.api.espn.com/apis/site/v2/sports/"
QQ = "https://matchweb.sports.qq.com/matchUnion/list"
COLLEGE = "basketball/mens-college-basketball"
COLUMNS = {
    "basketball/nba": "100000", "basketball/wnba": "100020", "basketball/nba-development": "100001", COLLEGE: "100110",
    "football/nfl": "100005", "baseball/mlb": "100800",
    "soccer/eng.1": "10082", "soccer/esp.1": "10120", "soccer/ita.1": "10108", "soccer/ger.1": "10129", "soccer/fra.1": "10142",
    "soccer/uefa.champions": "10046", "soccer/uefa.europa": "10047", "soccer/uefa.nations": "12906", "soccer/chn.1": "10542",
    "soccer/afc.champions": "16736", "soccer/ksa.1": "10614", "soccer/usa.1": "10457", "soccer/jpn.1": "10567",
}
first = datetime.strptime(sys.argv[1] if len(sys.argv) > 1 else "2026-08-01", "%Y-%m-%d")
today = datetime.now()


def get(url):
    for attempt in range(3):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "sports-scores/1.0"})
            return json.load(urllib.request.urlopen(request, timeout=20))
        except Exception as error:
            last = error
    sys.exit(f"no answer: {url}: {last}")


def family(league):
    """Clubs keep one number in every football competition, at both sources."""
    return "soccer" if league.startswith("soccer/") else league


def tencent(job):
    league, start = job
    end = min(start + timedelta(13), today)
    days = get(f"{QQ}?startTime={start:%Y-%m-%d}&endTime={end:%Y-%m-%d}&columnId={COLUMNS[league]}&index=1").get("data") or {}
    games = [game for day in days.values() if isinstance(day, list) for game in day]
    # The columns also list replays and talk shows, under another number.
    return league, [g for g in games if g["competitionId"] == COLUMNS[league] and g["matchPeriod"] == "2" and g["leftId"] not in ("", "0")]


def espn(job):
    league, dates = job
    extra = "&groups=50&limit=500" if league == COLLEGE else "&limit=900"
    result = []
    for event in get(f"{ESPN}{league}/scoreboard?dates={dates}{extra}")["events"]:
        sides = {side.get("homeAway"): side for side in event["competitions"][0]["competitors"]}
        if {"home", "away"} <= sides.keys() and event["status"]["type"]["state"] == "post":
            result.append((event["id"], event["date"][:16], sides["home"], sides["away"]))
    return league, result


def utc(game):
    return datetime.strptime(game["startTime"], "%Y-%m-%d %H:%M:%S") - timedelta(hours=8)


with ThreadPoolExecutor(8) as pool:
    left = defaultdict(dict)
    starts = [first + timedelta(days) for days in range(0, (today - first).days + 1, 14)]
    for league, games in pool.map(tencent, [(league, start) for league in COLUMNS for start in starts]):
        left[league].update({game["mid"]: game for game in games})
    # ESPN answers for a month at once, except where a month is too much.
    jobs = {(league, (utc(g) - timedelta(hours=5)).strftime("%Y%m%d" if league == COLLEGE else "%Y%m")) for league in COLUMNS for g in left[league].values()}
    right = defaultdict(dict)
    for league, games in pool.map(espn, sorted(jobs)):
        right[league].update({game[0]: game for game in games})
    lists = {league: [item["team"] for item in answer["sports"][0]["leagues"][0]["teams"]]
             for league, answer in zip(COLUMNS, pool.map(lambda league: get(f"{ESPN}{league}/teams?limit=1000"), COLUMNS))}

teams = {}  # (family, ESPN number) -> team
for league in COLUMNS:
    for _, _, home, away in right[league].values():
        for side in (home, away):
            teams[family(league), side["team"]["id"]] = side["team"]
for league, items in lists.items():
    teams.update({(family(league), team["id"]): team for team in items})

votes = defaultdict(Counter)  # (family, Tencent number) -> ESPN numbers
names, hosts_left = {}, defaultdict(Counter)
for league in COLUMNS:
    at = defaultdict(list)
    for _, start, home, away in right[league].values():
        at[start].append((home, away))
    for game in left[league].values():
        names[family(league), game["leftId"]], names[family(league), game["rightId"]] = game["leftName"], game["rightName"]
        score = (game["leftGoal"], game["rightGoal"])
        if score[0] == score[1]:
            continue  # says nothing about which side is which
        found = []
        for minutes in range(-10, 11, 5):
            for home, away in at[(utc(game) + timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M")]:
                if (home.get("score"), away.get("score")) == score: found.append((home, away, True))
                if (away.get("score"), home.get("score")) == score: found.append((away, home, False))
        if len(found) == 1:
            a, b, is_host = found[0]
            hosts_left[league][is_host] += 1
            votes[family(league), game["leftId"]][a["team"]["id"]] += 1
            votes[family(league), game["rightId"]][b["team"]["id"]] += 1

table, taken = defaultdict(dict), defaultdict(list)
for (kind, number), counts in votes.items():
    (team, count), *others = counts.most_common(2)
    if others:
        print(f"differs: {kind} {number} {names[kind, number]} {dict(counts)}")
    # Colleges play many small ones once; one game is not enough to go by there.
    if (others and others[0][1] * 3 > count) or (kind == COLLEGE and count < 2):
        continue
    taken[kind, team].append(number)
    info = teams[kind, team]
    short = info.get("abbreviation") or info["displayName"][:3].upper()
    table[kind][number] = [team, short, info["displayName"], info.get("color") or "", info.get("alternateColor") or ""]
for (kind, team), numbers in taken.items():
    if len(numbers) > 1:
        print(f"two for one: {kind} {teams[kind, team]['displayName']} {numbers}, left out")
        for number in numbers: del table[kind][number]

leagues = {}
for league, column in COLUMNS.items():
    known = {entry[0] for entry in table[family(league)].values()}
    listed = [team["id"] for team in lists[league]]
    missing = [team["displayName"] for team in lists[league] if team["id"] not in known]
    print(f"{league}: {len(left[league])} games, {len(listed) - len(missing)} of {len(listed)} teams, host on the left {dict(hosts_left[league])}", *missing[:8])
    leagues[league] = {"column": column, "hostLeft": hosts_left[league][True] > hosts_left[league][False], "teams": [t for t in listed if t in known]}

lines = ['{"leagues":{']
lines += [",\n".join(f"{json.dumps(k)}:{json.dumps(v, separators=(',', ':'))}" for k, v in leagues.items()), '},"teams":{']
lines += [",\n".join(f"{json.dumps(kind)}:{{\n" + ",\n".join(f"{json.dumps(n)}:{json.dumps(v, ensure_ascii=False, separators=(',', ':'))}" for n, v in sorted(items.items(), key=lambda i: int(i[0]))) + "}"
                     for kind, items in sorted(table.items())), "}}"]
text = "\n".join(lines) + "\n"
json.loads(text)
OUT.write_text(text, encoding="utf-8")
print(f"{OUT.name}: {sum(map(len, table.values()))} teams, {len(text) // 1024} KB")
