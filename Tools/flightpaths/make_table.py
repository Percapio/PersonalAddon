"""Builds Core/FlightPathData.lua, the length of every flight from one flight point to the next and where the
points are, from copies of three of the client's tables (Architecture/20261226-Phase30.md section 4.1 and
20261226-Patch07.md section 4.1).

Usage: python -I Tools/flightpaths/make_table.py <folder> <client build>

The folder holds TaxiNodes.csv, TaxiPath.csv and TaxiPathNode.csv of one build. Each is
https://wago.tools/db2/<table>/csv?build=<build>, downloaded into an empty folder. Only whole numbers and a
checked build reach the Lua file, so a bad download cannot write code into it. A failure prints its reason,
writes nothing and exits 1.
"""
import csv
import math
import pathlib
import re
import sys

DATA_FILE = pathlib.Path(__file__).resolve().parents[2] / "Core" / "FlightPathData.lua"

WHOLE_NUMBER = re.compile(r"-?[0-9]{1,9}")
# A waypoint's place. Its height may carry an exponent: "1.356337E-5".
DECIMAL = re.compile(r"-?[0-9]{1,6}(\.[0-9]{1,20})?(E-[0-9]{1,2})?")
CLIENT_BUILD = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+")

NODE_COLUMNS = {"ID": WHOLE_NUMBER, "Flags": WHOLE_NUMBER, "CharacterBitNumber": WHOLE_NUMBER,
                "Pos_0": DECIMAL, "Pos_1": DECIMAL}
PATH_COLUMNS = {"ID": WHOLE_NUMBER, "FromTaxiNode": WHOLE_NUMBER, "ToTaxiNode": WHOLE_NUMBER}
WAYPOINT_COLUMNS = {"PathID": WHOLE_NUMBER, "NodeIndex": WHOLE_NUMBER, "ContinentID": WHOLE_NUMBER,
                    "Loc_0": DECIMAL, "Loc_1": DECIMAL, "Loc_2": DECIMAL}

# The bits of a node's Flags that put it on a faction's flight map: 1 Alliance, 2 Horde, 3 both.
FACTION_BITS = 3

# The legs on which the mount changes to a faster speed, and the waypoint at which it does. It keeps that speed until
# it lands. No column says so: the first three are from the user's flights, the others from other players' times
# (Patch 07, Appendix A.3), and a leg that is not there any more fails the run.
FAST_FROM_WAYPOINT = {
    (10, 13): 8, (13, 10): 7, (11, 21): 42,
    (52, 3242): 0, (3242, 52): 0, (53, 3242): 0, (3242, 53): 0, (559, 3242): 0, (3242, 559): 0,
}

# Fewer legs than this is a download that was cut off; a leg this long is no leg.
FEWEST_LEGS = 200
LONGEST_LEG_YARDS = 60000

DATA_ROW = re.compile(r'\[([0-9]+)\] = "([0-9:/ ]+)"')

TEMPLATE = """\
-- Core/FlightPathData.lua
-- The yards from each flight point to the next, and where the points are, from the client's TaxiNodes,
-- TaxiPath and TaxiPathNode tables (Architecture/20261226-Phase30.md section 4, 20261226-Patch07.md
-- section 4). Core/FlightPaths.lua reads it.
--
-- WRITTEN BY Tools/flightpaths/make_table.py. Do not edit it: run the script on new copies of the
-- tables (Tools/README.md, "After a client patch").

local ADDON_NAME, ns = ...

ns.FLIGHT_PATH_DATA = {
    build = "%s",
    -- [the start's id] = "each stop's id:the yards to it", then, on a leg where the mount changes to its
    -- faster speed, "/the yards at which it does"
    legs = {
%s
    },
    -- [a flight point's id] = "yards north, yards west", as UnitPosition counts them
    points = {
%s
    },
}
"""


class TableFailure(Exception):
    """Why no table was written."""


def read_rows(folder, table, columns):
    """The rows of one table, each a dictionary, once every cell of columns reads like its pattern."""
    try:
        with open(pathlib.Path(folder) / f"{table}.csv", encoding="utf-8", newline="") as handle:
            reader = csv.DictReader(handle)
            for column in columns:
                if column not in (reader.fieldnames or ()):
                    raise TableFailure(f"{table} has no column {column}")
            for row in reader:
                for column, pattern in columns.items():
                    if row[column] is None or not pattern.fullmatch(row[column]):
                        raise TableFailure(f"{table}, line {reader.line_num}: {column} is not a number")
                yield row
    except (OSError, UnicodeDecodeError, csv.Error) as error:
        raise TableFailure(f"{table}.csv cannot be read: {error}") from error


def read_flight_points(folder):
    """The place, (north, west), of each node a faction's flight map shows, by its id."""
    return {int(row["ID"]): (float(row["Pos_0"]), float(row["Pos_1"]))
            for row in read_rows(folder, "TaxiNodes", NODE_COLUMNS)
            if int(row["CharacterBitNumber"]) > 0 and int(row["Flags"]) & FACTION_BITS}


def read_waypoints(folder):
    """Each path's waypoints, (index, continent, (x, y, z)), in the order they are flown."""
    waypoints = {}
    for row in read_rows(folder, "TaxiPathNode", WAYPOINT_COLUMNS):
        place = (float(row["Loc_0"]), float(row["Loc_1"]), float(row["Loc_2"]))
        waypoints.setdefault(int(row["PathID"]), []).append((int(row["NodeIndex"]), int(row["ContinentID"]), place))
    for line in waypoints.values():
        line.sort()
    return waypoints


def yards_along(line):
    """The straight distances from each waypoint to the next, in three dimensions, added and rounded."""
    return round(sum(math.dist(here[2], there[2]) for here, there in zip(line, line[1:])))


def read_legs(folder, points):
    """The (yards, yards before the faster speed or None) from start to stop, for every path that joins two flight
    points on one continent."""
    waypoints = read_waypoints(folder)
    legs = {}
    for row in read_rows(folder, "TaxiPath", PATH_COLUMNS):
        path, start, stop = int(row["ID"]), int(row["FromTaxiNode"]), int(row["ToTaxiNode"])
        line = waypoints.get(path, [])
        if start == stop or start not in points or stop not in points or len(line) < 2:
            continue
        if len({continent for _, continent, _ in line}) != 1:
            continue
        yards = yards_along(line)
        if not 0 < yards <= LONGEST_LEG_YARDS:
            raise TableFailure(f"path {path} is {yards} yards long")
        fast_from = FAST_FROM_WAYPOINT.get((start, stop))
        if fast_from is not None and fast_from >= len(line) - 1:
            raise TableFailure(f"path {path} has no waypoint {fast_from} to change speed at")
        leg = (yards, None if fast_from is None else yards_along(line[:fast_from + 1]))
        if legs.setdefault((start, stop), leg) != leg:
            raise TableFailure(f"two paths of different lengths lead from {start} to {stop}")
    gone = set(FAST_FROM_WAYPOINT) - set(legs)
    if gone:
        raise TableFailure(f"no path joins {sorted(gone)}, where the mount changes speed")
    return legs


def data_rows(legs):
    """The data file's rows: ascending by start, and by stop within one."""
    stops_by_start = {}
    for start, stop in sorted(legs):
        yards, fast_from = legs[start, stop]
        fast = "" if fast_from is None else f"/{fast_from}"
        stops_by_start.setdefault(start, []).append(f"{stop}:{yards}{fast}")
    return [f'        [{start}] = "{" ".join(stops)}",' for start, stops in stops_by_start.items()]


def point_rows(points, legs):
    """A row for each flight point a leg leaves or reaches: ascending."""
    used = sorted({point for leg in legs for point in leg})
    return [f'        [{point}] = "{round(points[point][0])} {round(points[point][1])}",' for point in used]


def legs_in(lua_text):
    """The legs in a data file, as this script wrote it: each leg's text."""
    legs = {}
    for start, stops in DATA_ROW.findall(lua_text):
        for pair in stops.split():
            stop, _, yards = pair.partition(":")
            if yards:
                legs[int(start), int(stop)] = yards
    return legs


def leg_text(leg):
    yards, fast_from = leg
    return f"{yards}" if fast_from is None else f"{yards}/{fast_from}"


def make_table(folder, client_build, data_file=DATA_FILE):
    if not CLIENT_BUILD.fullmatch(client_build):
        raise TableFailure("the client build must read like 1.60.1.71619")
    points = read_flight_points(folder)
    legs = read_legs(folder, points)
    if len(legs) < FEWEST_LEGS:
        raise TableFailure(f"only {len(legs)} legs: a download looks cut off")
    try:
        before = legs_in(data_file.read_text(encoding="utf-8")) if data_file.exists() else {}
        text = TEMPLATE % (client_build, "\n".join(data_rows(legs)), "\n".join(point_rows(points, legs)))
        data_file.write_bytes(text.encode("ascii"))
    except OSError as error:
        raise TableFailure(f"the data file cannot be written: {error}") from error
    return {
        "legs": len(legs),
        "points": len({start for start, _ in legs}),
        "added": len(set(legs) - set(before)),
        "removed": len(set(before) - set(legs)),
        "changed": sum(1 for leg in legs if leg in before and before[leg] != leg_text(legs[leg])),
    }


def main(arguments):
    if len(arguments) != 2:
        print(__doc__)
        return 1
    try:
        counts = make_table(arguments[0], arguments[1])
    except TableFailure as failure:
        print(f"nothing written: {failure}")
        return 1
    print("{legs} legs from {points} flight points; {added} added, {removed} removed, {changed} changed".format(**counts))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
