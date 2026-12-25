from hausmeister_push.content import CONTENT_ATTRIBUTES, content_state


def test_filters_attributes_and_converts_last_changed():
    state = {
        "entity_id": "timer.laundry",
        "state": "active",
        "attributes": {"friendly_name": "Laundry", "finishes_at": "2026-01-01T12:00:00+00:00", "editable": True},
        "last_changed": "2026-01-01T11:00:00+00:00",
    }
    content = content_state(state)
    assert content == {
        "state": "active",
        "attributes": {"friendly_name": "Laundry", "finishes_at": "2026-01-01T12:00:00+00:00"},
        "lastChanged": 1767265200.0,
    }


def test_missing_entity_is_unavailable_without_last_changed():
    assert content_state(None) == {"state": "unavailable", "attributes": {}}


def test_attribute_keys_match_the_app():
    # Shared/LiveActivity/EntityActivityAttributes.swift: ContentState.attributeKeys
    swift = open("../Shared/LiveActivity/EntityActivityAttributes.swift").read()
    line = next(l for l in swift.splitlines() if "static let attributeKeys" in l)
    keys = {part.strip(' "') for part in line.split("[", 1)[1].split("]", 1)[0].split(",")}
    assert keys == set(CONTENT_ATTRIBUTES)
