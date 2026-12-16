#!/usr/bin/env python3
"""Usage: compare_campaign_ai_messages.py <campaign_ai_msg.lua> <campaign AI script directory>

Fails when the game has a message number that the campaign AI lacks or uses for something else.
"""

import pathlib
import re
import sys

# Check each table in campaign_ai_msg.lua and enums in the AI scripts for the same values.
ENUM_BY_TABLE = {
    "topic": "ELuaMsg",
    "signal": "ESignal",
    "aiState": "EAIStateParam",
    "updateLoop": "EUpdateLoopParam",
    "construct": "EConstructParam",
    "base": "EBaseParam",
    "baseState": "EBaseState",
    "plan": "EPlanParam",
    "military": "EMilitaryParam",
    "squad": "ESquadParam",
    "task": "ESquadTask",
    "pathing": "ESquadPath",
    "region": "ERegionParam",
}

# The AI defines these in C++, not in its scripts.
TABLES_WITHOUT_ENUM = {"structMask"}

LUA_TABLE = re.compile(r"^local (\w+) = \{(.*?)^\}", re.MULTILINE | re.DOTALL)
SCRIPT_ENUM = re.compile(r"^enum (\w+) \{(.*?)^\}", re.MULTILINE | re.DOTALL)
NUMBERED_NAME = re.compile(r"^\s*(\w+)\s*=\s*(0x[0-9A-Fa-f]+|\d+)\s*,", re.MULTILINE)


def read_numbers(pattern, text):
    return {
        block_name: {name: int(number, 0) for name, number in NUMBERED_NAME.findall(body)}
        for block_name, body in pattern.findall(text)
    }


def compare_numbers(game_tables, ai_enums):
    problems = []
    for table, game_numbers in game_tables.items():
        if not game_numbers or table in TABLES_WITHOUT_ENUM:
            continue
        if table not in ENUM_BY_TABLE:
            problems.append(f"{table}: add this table to ENUM_BY_TABLE in {pathlib.Path(__file__).name}")
            continue
        enum = ENUM_BY_TABLE[table]
        ai_names = {number: name for name, number in ai_enums.get(enum, {}).items()}
        for name, number in game_numbers.items():
            if number not in ai_names:
                problems.append(f"{table}.{name} = {number}: the AI has no {enum} with this number")
            elif ai_names[number] != name:
                problems.append(f"{table}.{name} = {number}: the AI uses this number for {enum}::{ai_names[number]}")
    return problems


def main(game_file, ai_script_directory):
    game_tables = read_numbers(LUA_TABLE, pathlib.Path(game_file).read_text(encoding="utf-8"))
    ai_enums = {}
    for script in sorted(pathlib.Path(ai_script_directory).rglob("*.as")):
        ai_enums.update(read_numbers(SCRIPT_ENUM, script.read_text(encoding="utf-8")))

    missing_tables = ENUM_BY_TABLE.keys() - game_tables.keys()
    if missing_tables or not ai_enums:
        sys.exit(f"::error::Could not read tables {sorted(missing_tables)} and {len(ai_enums)} enums")

    problems = compare_numbers(game_tables, ai_enums)
    for problem in problems:
        print(f"::error title=Campaign AI is out of step::{problem}")
    print(f"{len(problems)} message numbers do not match")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
