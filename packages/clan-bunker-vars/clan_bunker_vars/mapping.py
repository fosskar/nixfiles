from dataclasses import dataclass

from clan_lib.errors import ClanError

ADMIN_VARS_GROUP = "clan-admin-vars"
ADMIN_HOSTKEYS_GROUP = "clan-admin-hostkeys"
PLACEHOLDER_BUNKER_ID = "0" * 64
MAX_NAME_BYTES = 255


@dataclass(frozen=True)
class SecretCoord:
    group: str
    name: str


def _validate_part(label: str, value: str) -> None:
    if not value:
        msg = f"empty {label} in bunker secret mapping"
        raise ClanError(msg)
    if "@" in value or "/" in value or ":" in value:
        msg = f"invalid character in {label} {value!r}; '@', '/', and ':' are reserved"
        raise ClanError(msg)


def _validate_coord(coord: SecretCoord) -> SecretCoord:
    if len(coord.group.encode()) > MAX_NAME_BYTES:
        msg = f"bunker group name exceeds {MAX_NAME_BYTES} bytes: {coord.group}"
        raise ClanError(msg)
    if len(coord.name.encode()) > MAX_NAME_BYTES:
        msg = f"bunker secret name exceeds {MAX_NAME_BYTES} bytes: {coord.name}"
        raise ClanError(msg)
    return coord


def deployed_coord(
    placement_kind: str,
    placement_key: str,
    generator_name: str,
    var_name: str,
) -> SecretCoord:
    _validate_part("generator", generator_name)
    _validate_part("var", var_name)
    if placement_kind == "per-machine":
        _validate_part("machine", placement_key)
        coord = SecretCoord(
            group=f"clan-host-{placement_key}",
            name=f"{generator_name}--{var_name}",
        )
    elif placement_kind == "shared":
        coord = SecretCoord(
            group=f"clan-shared-{generator_name}--{var_name}",
            name="value",
        )
    elif placement_kind == "per-export":
        _validate_part("export", placement_key)
        coord = SecretCoord(
            group=f"clan-export-{placement_key}",
            name=f"{generator_name}--{var_name}",
        )
    else:
        msg = f"unknown placement kind: {placement_kind}"
        raise ClanError(msg)
    return _validate_coord(coord)


def undeployed_coord(
    placement_kind: str,
    placement_key: str,
    generator_name: str,
    var_name: str,
) -> SecretCoord:
    _validate_part("generator", generator_name)
    _validate_part("var", var_name)
    if placement_kind == "per-machine":
        _validate_part("machine", placement_key)
        name = f"host@{placement_key}@{generator_name}@{var_name}"
    elif placement_kind == "shared":
        name = f"shared@{generator_name}@{var_name}"
    elif placement_kind == "per-export":
        _validate_part("export", placement_key)
        name = f"export@{placement_key}@{generator_name}@{var_name}"
    else:
        msg = f"unknown placement kind: {placement_kind}"
        raise ClanError(msg)
    return _validate_coord(SecretCoord(group=ADMIN_VARS_GROUP, name=name))


def systemd_credential_id(
    placement_kind: str,
    placement_key: str,
    generator_name: str,
    var_name: str,
) -> str:
    coord = deployed_coord(placement_kind, placement_key, generator_name, var_name)
    cred = f"{coord.name}@{coord.group}"
    if len(cred.encode()) > MAX_NAME_BYTES:
        msg = f"systemd credential id exceeds {MAX_NAME_BYTES} bytes: {cred}"
        raise ClanError(msg)
    return cred
