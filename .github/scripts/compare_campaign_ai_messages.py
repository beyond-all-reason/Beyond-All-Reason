#!/usr/bin/env python3
"""Usage: compare_campaign_ai_messages.py <campaign_ai_msg.lua> <campaign AI script directory>

Prints a Markdown list of the game's message numbers that the campaign AI does not share.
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
    mismatches = []
    for table, enum in ENUM_BY_TABLE.items():
        ai_names = {number: name for name, number in ai_enums.get(enum, {}).items()}
        for name, number in game_tables[table].items():
            if number not in ai_names:
                mismatches.append(f"`{table}.{name}` is {number}. The AI's `{enum}` has no {number}.")
            elif ai_names[number] != name:
                mismatches.append(f"`{table}.{name}` is {number}. The AI's `{enum}` uses {number} for `{ai_names[number]}`.")
    return mismatches


def main(game_file, ai_script_directory):
    game_tables = read_numbers(LUA_TABLE, pathlib.Path(game_file).read_text(encoding="utf-8"))
    ai_enums = {}
    for script in sorted(pathlib.Path(ai_script_directory).rglob("*.as")):
        ai_enums.update(read_numbers(SCRIPT_ENUM, script.read_text(encoding="utf-8")))

    for table in ENUM_BY_TABLE:
        if table not in game_tables:
            sys.exit(f"::error::{game_file} has no table named {table}.")
    for table, game_numbers in game_tables.items():
        if game_numbers and table not in ENUM_BY_TABLE and table not in TABLES_WITHOUT_ENUM:
            sys.exit(f"::error::ENUM_BY_TABLE has no entry for {table}.")
    if not ai_enums:
        sys.exit(f"::error::{ai_script_directory} has no enums.")

    for mismatch in compare_numbers(game_tables, ai_enums):
        print(f"- {mismatch}")


if __name__ == "__main__":
    main(*sys.argv[1:])
