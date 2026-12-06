"""Builds Core/RecipeColourData.lua, the skills at which recipes change colour, from a copy of the
client's SkillLineAbility table (Architecture/20261206-Patch05.md section 3.3).

Usage: python -I Tools/recipecolours/make_table.py <csv file> <client build>

The copy is https://wago.tools/db2/SkillLineAbility/csv?build=<build>, downloaded into an empty folder.
Only whole numbers and a checked build reach the Lua file, so a bad download cannot write code into it.
A failure prints its reason, writes nothing and exits 1.
"""
import csv
import pathlib
import re
import sys

DATA_FILE = pathlib.Path(__file__).resolve().parents[2] / "Core" / "RecipeColourData.lua"

# The table's columns: the recipe's id, and the skills at which it turns yellow and grey.
RECIPE, YELLOW, GREY = "Spell", "TrivialSkillLineRankLow", "TrivialSkillLineRankHigh"
WHOLE_NUMBER = re.compile(r"-?[0-9]{1,9}")
CLIENT_BUILD = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+")

# Fewer recipes than this is a download that was cut off.
FEWEST_RECIPES = 2000
RECIPES_PER_ROW = 12

DATA_ROW = re.compile(r'\{ ([0-9]+), ([0-9]+), "([0-9 ]+)" \}')

TEMPLATE = """\
-- Core/RecipeColourData.lua
-- The skills at which each recipe turns yellow and grey, from the client's SkillLineAbility
-- table (Architecture/20261206-Patch05.md section 3). Core/RecipeColours.lua reads it.
--
-- WRITTEN BY Tools/recipecolours/make_table.py. Do not edit it: run the script on a new copy of
-- the table (Tools/README.md, "After a client patch").

local ADDON_NAME, ns = ...

ns.RECIPE_COLOUR_DATA = {
    build = "%s",
    -- { the yellow point, the grey point, the recipes' ids }
    rows = {
%s
    },
}
"""


class TableFailure(Exception):
    """Why no table was written."""


def read_points(csv_file):
    """Each recipe's (yellow, grey) points, for every row with a grey point."""
    points = {}
    try:
        with open(csv_file, encoding="utf-8", newline="") as handle:
            reader = csv.DictReader(handle)
            for column in (RECIPE, YELLOW, GREY):
                if column not in (reader.fieldnames or ()):
                    raise TableFailure(f"the file has no column {column}")
            for row in reader:
                cells = [row[column] for column in (RECIPE, YELLOW, GREY)]
                if not all(cell is not None and WHOLE_NUMBER.fullmatch(cell) for cell in cells):
                    raise TableFailure(f"line {reader.line_num} has a cell that is not a whole number")
                recipe, yellow, grey = map(int, cells)
                if grey <= 0:
                    continue
                if points.setdefault(recipe, (yellow, grey)) != (yellow, grey):
                    raise TableFailure(f"recipe {recipe} has two different pairs of points")
    except (OSError, UnicodeDecodeError, csv.Error) as error:
        raise TableFailure(f"the file cannot be read: {error}") from error
    return points


def data_rows(kept):
    """The data file's rows: ascending by yellow point, grey point and recipe."""
    recipes_by_points = {}
    for recipe in sorted(kept):
        recipes_by_points.setdefault(kept[recipe], []).append(recipe)
    rows = []
    for yellow, grey in sorted(recipes_by_points):
        recipes = recipes_by_points[yellow, grey]
        for start in range(0, len(recipes), RECIPES_PER_ROW):
            ids = " ".join(map(str, recipes[start:start + RECIPES_PER_ROW]))
            rows.append(f'        {{ {yellow}, {grey}, "{ids}" }},')
    return rows


def points_in(lua_text):
    """Each recipe's points in a data file, as this script wrote it."""
    return {int(recipe): (int(yellow), int(grey))
            for yellow, grey, recipes in DATA_ROW.findall(lua_text) for recipe in recipes.split()}


def make_table(csv_file, client_build, data_file=DATA_FILE):
    if not CLIENT_BUILD.fullmatch(client_build):
        raise TableFailure("the client build must read like 1.60.1.71309")
    points = read_points(csv_file)
    kept = {recipe: pair for recipe, pair in points.items() if recipe > 0 and 0 < pair[0] <= pair[1]}
    if len(kept) < FEWEST_RECIPES:
        raise TableFailure(f"only {len(kept)} recipes: the download looks cut off")
    try:
        before = points_in(data_file.read_text(encoding="utf-8")) if data_file.exists() else {}
        text = TEMPLATE % (client_build, "\n".join(data_rows(kept)))
        data_file.write_bytes(text.encode("ascii"))
    except OSError as error:
        raise TableFailure(f"the data file cannot be written: {error}") from error
    return {
        "kept": len(kept),
        "leftOut": sorted(set(points) - set(kept)),
        "added": len(set(kept) - set(before)),
        "removed": len(set(before) - set(kept)),
        "changed": sum(1 for recipe in kept if recipe in before and before[recipe] != kept[recipe]),
    }


def main(arguments):
    if len(arguments) != 2:
        print(__doc__)
        return 1
    try:
        summary = make_table(arguments[0], arguments[1])
    except TableFailure as failure:
        print(f"nothing written: {failure}")
        return 1
    print("{kept} recipes; left out {leftOut}; {added} added, {removed} removed, {changed} changed".format(**summary))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
