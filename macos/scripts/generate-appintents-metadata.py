#!/usr/bin/env python3
from __future__ import annotations
"""
Generates Apple LinkMetadata (`Metadata.appintents/extract.actionsdata` & `version.json`)
for `Thingsbook.app` and `ThingsbookWidgets.appex` when building with SwiftPM / CommandLineTools
(or as a verified fallback after `xcrun appintentsmetadataprocessor`).
"""

import json
import sys
from pathlib import Path


def load_mangled_map(constvals_paths: list[Path]) -> dict[str, str]:
    mapping: dict[str, str] = {}
    for p in constvals_paths:
        if not p.is_file():
            continue
        try:
            items = json.loads(p.read_text(encoding="utf-8"))
            if isinstance(items, list):
                for entry in items:
                    tname = entry.get("typeName")
                    mangled = entry.get("mangledTypeName")
                    if tname and mangled:
                        mapping[tname] = mangled
        except Exception:
            continue
    return mapping


def loc_str(text: str) -> dict:
    return {"alternatives": [], "key": text}


def prim_type(type_id: int) -> dict:
    # LinkMetadata primitive typeIdentifiers: 0 = String, 1 = Bool, 2 = Int
    return {"primitive": {"wrapper": {"typeIdentifier": type_id}}}


def make_param(
    name: str,
    title: str,
    value_type: dict,
    is_optional: bool = False,
    default_meta: list | None = None,
) -> dict:
    has_default = bool(default_meta)
    return {
        "capabilities": 1 if has_default else 0,
        "dynamicOptionsSupport": 0,
        "inputConnectionBehavior": 0,
        "isInput": False,
        "isOptional": is_optional,
        "name": name,
        "resolvableInputTypes": [],
        "title": loc_str(title),
        "typeSpecificMetadata": default_meta or [],
        "valueType": value_type,
    }


def make_action(
    identifier: str,
    fq_type: str,
    mangled: str,
    title: str,
    description: str,
    open_app: bool,
    parameters: list[dict],
    output_type: dict | None = None,
    provides_dialog: bool = False,
    is_discoverable: bool = True,
) -> dict:
    flags = 0
    if output_type is not None:
        flags |= 1
    if provides_dialog:
        flags |= 4
    action = {
        "assistantDefinedSchemaTraits": [],
        "assistantDefinedSchemas": [],
        "authenticationPolicy": 0,
        "availabilityAnnotations": {
            "LNPlatformNameWildcard": {"introducedVersion": "*"}
        },
        "descriptionMetadata": {
            "descriptionText": loc_str(description),
            "searchKeywords": [],
        },
        "effectiveBundleIdentifiers": [],
        "fullyQualifiedTypeName": fq_type,
        "identifier": identifier,
        "isAuthPolExplicit": False,
        "isDiscoverable": is_discoverable,
        "mangledTypeName": mangled,
        "mangledTypeNameByBundleIdentifier": {},
        "mangledTypeNameByBundleIdentifierV2": {},
        "mangledTypeNameV2": mangled,
        "openAppWhenRun": open_app,
        "outputFlags": flags,
        "parameters": parameters,
        "presentationStyle": 0,
        "requiredCapabilities": [],
        "supportedModes": 2 if open_app else 3,
        "systemProtocolMetadata": [],
        "systemProtocolMetadataV2": [],
        "systemProtocols": [],
        "title": loc_str(title),
        "typeSpecificMetadata": [],
        "visibilityMetadata": {
            "assistantOnly": False,
            "isDiscoverable": is_discoverable,
        },
    }
    if output_type is not None:
        action["outputType"] = output_type
    return action


def build_main_app_metadata(mangled_map: dict[str, str]) -> dict:
    m_list_enum = mangled_map.get(
        "ThingsbookMac.ThingsbookShortcutListEnum",
        "13ThingsbookMac0A16ShortcutListEnumO",
    )
    m_sched_enum = mangled_map.get(
        "ThingsbookMac.ThingsbookCreateScheduleEnum",
        "13ThingsbookMac0A18CreateScheduleEnumO",
    )
    m_create = mangled_map.get(
        "ThingsbookMac.CreateThingsbookTodoIntent",
        "13ThingsbookMac06CreateA10TodoIntentV",
    )
    m_today = mangled_map.get(
        "ThingsbookMac.GetTodayTodosIntent",
        "13ThingsbookMac19GetTodayTodosIntentV",
    )
    m_complete = mangled_map.get(
        "ThingsbookMac.CompleteThingsbookTodoIntent",
        "13ThingsbookMac08CompleteA10TodoIntentV",
    )
    m_open = mangled_map.get(
        "ThingsbookMac.OpenThingsbookViewIntent",
        "13ThingsbookMac04OpenA10ViewIntentV",
    )
    m_focus = mangled_map.get(
        "ThingsbookMac.StartThingsbookFocusIntent",
        "13ThingsbookMac05StartA11FocusIntentV",
    )
    m_provider = mangled_map.get(
        "ThingsbookMac.ThingsbookAppShortcutsProvider",
        "13ThingsbookMac0A20AppShortcutsProviderV",
    )

    enums = [
        {
            "assistantDefinedSchemas": [],
            "availabilityAnnotations": {
                "LNPlatformNameWildcard": {"introducedVersion": "*"}
            },
            "cases": [
                {"displayRepresentation": {"title": loc_str("Inbox")}, "identifier": "inbox"},
                {"displayRepresentation": {"title": loc_str("Today")}, "identifier": "today"},
                {"displayRepresentation": {"title": loc_str("Planned")}, "identifier": "upcoming"},
                {"displayRepresentation": {"title": loc_str("Anytime")}, "identifier": "anytime"},
                {"displayRepresentation": {"title": loc_str("Someday")}, "identifier": "someday"},
                {"displayRepresentation": {"title": loc_str("Logbook")}, "identifier": "logbook"},
            ],
            "displayTypeName": loc_str("Thingsbook List"),
            "effectiveBundleIdentifiers": [],
            "fullyQualifiedTypeName": "ThingsbookMac.ThingsbookShortcutListEnum",
            "identifier": "ThingsbookShortcutListEnum",
            "isSystem": False,
            "mangledTypeName": m_list_enum,
            "mangledTypeNameByBundleIdentifier": {},
            "systemProtocolMetadata": [],
            "visibilityMetadata": {"assistantOnly": False, "isDiscoverable": True},
        },
        {
            "assistantDefinedSchemas": [],
            "availabilityAnnotations": {
                "LNPlatformNameWildcard": {"introducedVersion": "*"}
            },
            "cases": [
                {"displayRepresentation": {"title": loc_str("Inbox")}, "identifier": "inbox"},
                {"displayRepresentation": {"title": loc_str("Today")}, "identifier": "today"},
                {"displayRepresentation": {"title": loc_str("This Evening")}, "identifier": "evening"},
                {"displayRepresentation": {"title": loc_str("Anytime")}, "identifier": "anytime"},
                {"displayRepresentation": {"title": loc_str("Someday")}, "identifier": "someday"},
            ],
            "displayTypeName": loc_str("When Schedule"),
            "effectiveBundleIdentifiers": [],
            "fullyQualifiedTypeName": "ThingsbookMac.ThingsbookCreateScheduleEnum",
            "identifier": "ThingsbookCreateScheduleEnum",
            "isSystem": False,
            "mangledTypeName": m_sched_enum,
            "mangledTypeNameByBundleIdentifier": {},
            "systemProtocolMetadata": [],
            "visibilityMetadata": {"assistantOnly": False, "isDiscoverable": True},
        },
    ]

    actions = {
        "CreateThingsbookTodoIntent": make_action(
            identifier="CreateThingsbookTodoIntent",
            fq_type="ThingsbookMac.CreateThingsbookTodoIntent",
            mangled=m_create,
            title="Create Thingsbook To-Do",
            description="Creates a new To-Do in Thingsbook with optional notes, schedule, duration, and Private flag.",
            open_app=False,
            parameters=[
                make_param("title", "Title", prim_type(0), is_optional=False),
                make_param(
                    "notes",
                    "Notes",
                    prim_type(0),
                    is_optional=False,
                    default_meta=["LNValueTypeSpecificMetadataKeyDefaultValue", {"string": {"wrapper": ""}}],
                ),
                make_param(
                    "schedule",
                    "Schedule",
                    {"linkEnumeration": {"wrapper": {"identifier": "ThingsbookCreateScheduleEnum"}}},
                    is_optional=False,
                    default_meta=["LNValueTypeSpecificMetadataKeyDefaultValue", {"string": {"wrapper": "today"}}],
                ),
                make_param("durationMinutes", "Duration (Minutes)", prim_type(2), is_optional=True),
                make_param(
                    "isPrivate",
                    "Private (Exclude from Work Capacity)",
                    prim_type(1),
                    is_optional=False,
                    default_meta=["LNValueTypeSpecificMetadataKeyDefaultValue", {"bool": {"wrapper": False}}],
                ),
            ],
            output_type=prim_type(0),
            provides_dialog=True,
        ),
        "GetTodayTodosIntent": make_action(
            identifier="GetTodayTodosIntent",
            fq_type="ThingsbookMac.GetTodayTodosIntent",
            mangled=m_today,
            title="Get Today's Thingsbook To-Dos",
            description="Returns your open To-Dos scheduled for Today in Thingsbook.",
            open_app=False,
            parameters=[],
            output_type={
                "array": {
                    "wrapper": {
                        "capabilities": 3,
                        "memberValueType": prim_type(0),
                    }
                }
            },
            provides_dialog=True,
        ),
        "CompleteThingsbookTodoIntent": make_action(
            identifier="CompleteThingsbookTodoIntent",
            fq_type="ThingsbookMac.CompleteThingsbookTodoIntent",
            mangled=m_complete,
            title="Complete Thingsbook To-Do",
            description="Marks a matching open To-Do in Thingsbook as completed.",
            open_app=False,
            parameters=[
                make_param("query", "Title or Task ID", prim_type(0), is_optional=False),
            ],
            output_type=prim_type(1),
            provides_dialog=True,
        ),
        "OpenThingsbookViewIntent": make_action(
            identifier="OpenThingsbookViewIntent",
            fq_type="ThingsbookMac.OpenThingsbookViewIntent",
            mangled=m_open,
            title="Open Thingsbook List",
            description="Opens Thingsbook directly to Inbox, Today, Planned, Anytime, Someday, or Logbook.",
            open_app=True,
            parameters=[
                make_param(
                    "targetList",
                    "List",
                    {"linkEnumeration": {"wrapper": {"identifier": "ThingsbookShortcutListEnum"}}},
                    is_optional=False,
                    default_meta=["LNValueTypeSpecificMetadataKeyDefaultValue", {"string": {"wrapper": "today"}}],
                ),
            ],
            output_type=None,
            provides_dialog=False,
        ),
        "StartThingsbookFocusIntent": make_action(
            identifier="StartThingsbookFocusIntent",
            fq_type="ThingsbookMac.StartThingsbookFocusIntent",
            mangled=m_focus,
            title="Start Thingsbook Focus Timer",
            description="Starts the Thingsbook Focus Timer on a matching To-Do or your top Today To-Do.",
            open_app=True,
            parameters=[
                make_param("taskQuery", "Optional To-Do Title", prim_type(0), is_optional=True),
            ],
            output_type=None,
            provides_dialog=True,
        ),
    }

    auto_shortcuts = [
        {
            "actionIdentifier": "CreateThingsbookTodoIntent",
            "availabilityAnnotations": {"LNPlatformNameWildcard": {"introducedVersion": "*"}},
            "phraseTemplates": [
                loc_str("Add a To-Do in ${applicationName}"),
                loc_str("Create a task in ${applicationName}"),
            ],
            "shortTitle": loc_str("New To-Do"),
            "systemImageName": "plus.circle.fill",
        },
        {
            "actionIdentifier": "GetTodayTodosIntent",
            "availabilityAnnotations": {"LNPlatformNameWildcard": {"introducedVersion": "*"}},
            "phraseTemplates": [
                loc_str("What's on Today in ${applicationName}"),
                loc_str("Show my Today list in ${applicationName}"),
            ],
            "shortTitle": loc_str("Today's To-Dos"),
            "systemImageName": "sun.max.fill",
        },
        {
            "actionIdentifier": "OpenThingsbookViewIntent",
            "availabilityAnnotations": {"LNPlatformNameWildcard": {"introducedVersion": "*"}},
            "phraseTemplates": [
                loc_str("Open list in ${applicationName}"),
                loc_str("Show list in ${applicationName}"),
            ],
            "shortTitle": loc_str("Open List"),
            "systemImageName": "sidebar.left",
        },
        {
            "actionIdentifier": "StartThingsbookFocusIntent",
            "availabilityAnnotations": {"LNPlatformNameWildcard": {"introducedVersion": "*"}},
            "phraseTemplates": [
                loc_str("Start Focus Timer in ${applicationName}"),
            ],
            "shortTitle": loc_str("Start Focus"),
            "systemImageName": "timer",
        },
    ]

    return {
        "actions": actions,
        "assistantEntities": [],
        "assistantIntentNegativePhrases": [],
        "assistantIntents": [],
        "autoShortcutProviderMangledName": m_provider,
        "autoShortcuts": auto_shortcuts,
        "entities": {},
        "enums": enums,
        "generator": {"name": "xcode-tools", "version": "16C5032a"},
        "negativePhrases": [],
        "queries": {},
        "shortcutTileColor": 4,
        "version": 1,
    }


def build_widget_extension_metadata(mangled_map: dict[str, str]) -> dict:
    m_complete = mangled_map.get(
        "ThingsbookWidgets.CompleteWidgetTodoIntent",
        "17ThingsbookWidgets24CompleteWidgetTodoIntentV",
    )
    actions = {
        "CompleteWidgetTodoIntent": make_action(
            identifier="CompleteWidgetTodoIntent",
            fq_type="ThingsbookWidgets.CompleteWidgetTodoIntent",
            mangled=m_complete,
            title="Complete To-Do",
            description="Completes a To-Do directly from a native Thingsbook macOS Widget.",
            open_app=False,
            parameters=[
                make_param("taskId", "Task ID", prim_type(0), is_optional=False),
            ],
            output_type=None,
            provides_dialog=False,
            is_discoverable=False,
        )
    }
    return {
        "actions": actions,
        "assistantEntities": [],
        "assistantIntentNegativePhrases": [],
        "assistantIntents": [],
        "autoShortcuts": [],
        "entities": {},
        "enums": [],
        "generator": {"name": "xcode-tools", "version": "16C5032a"},
        "negativePhrases": [],
        "queries": {},
        "shortcutTileColor": 4,
        "version": 1,
    }


def write_metadata_bundle(out_dir: Path, payload: dict) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    version_json = {"toolsVersion": "16C5032a", "version": "3.0"}
    (out_dir / "version.json").write_text(
        json.dumps(version_json, indent=2) + "\n", encoding="utf-8"
    )
    (out_dir / "extract.actionsdata").write_text(
        json.dumps(payload, separators=(",", ":")), encoding="utf-8"
    )


def main() -> int:
    if len(sys.argv) < 4:
        print(
            "Usage: generate-appintents-metadata.py <main|widget> <output_metadata_dir> <build_search_dir>",
            file=sys.stderr,
        )
        return 1
    mode = sys.argv[1]
    out_dir = Path(sys.argv[2])
    search_dir = Path(sys.argv[3])
    constvals = list(search_dir.rglob("*.swiftconstvalues")) if search_dir.exists() else []
    mangled_map = load_mangled_map(constvals)

    if mode == "main":
        payload = build_main_app_metadata(mangled_map)
    elif mode == "widget":
        payload = build_widget_extension_metadata(mangled_map)
    else:
        print(f"Unknown mode: {mode}", file=sys.stderr)
        return 1

    write_metadata_bundle(out_dir, payload)
    print(f"Generated {mode} Metadata.appintents ({len(payload['actions'])} actions) -> {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
