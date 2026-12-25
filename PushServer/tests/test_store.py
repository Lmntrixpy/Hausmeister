from hausmeister_push.store import Registration, RegistrationStore


def make(activity_id="a1", entity_id="light.kitchen", created_at=1000.0):
    return Registration(activity_id, entity_id, "ab" * 32, "development", created_at)


def test_persists_and_reloads(tmp_path):
    path = tmp_path / "registrations.json"
    store = RegistrationStore(path)
    store.upsert(make())
    reloaded = RegistrationStore(path)
    assert reloaded.get("a1") == make()
    assert reloaded.for_entity("light.kitchen") == [make()]
    assert oct(path.stat().st_mode & 0o777) == "0o600"


def test_prune_drops_old_registrations(tmp_path):
    store = RegistrationStore(tmp_path / "r.json")
    store.upsert(make("old", created_at=0))
    store.upsert(make("new", created_at=10_000))
    removed = store.prune(max_age_seconds=5_000, now=10_001)
    assert [r.activity_id for r in removed] == ["old"]
    assert len(store) == 1


def test_corrupt_file_starts_empty(tmp_path):
    path = tmp_path / "r.json"
    path.write_text("{not json")
    assert len(RegistrationStore(path)) == 0
