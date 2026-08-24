"""
protocol -- wire protocol for Bowers & Wilkins Px/Pi headphones.

Standard library only.
"""
import struct

SERVICE = "85ba93a5-09ac-439a-8cc4-1c3f0cb4f29f"
CHR_REQUEST = "ada50ce9-67b8-4a97-9d8e-37e1d083156c"
CHR_RESPONSE = "cb909093-3559-4b0c-9a7f-3f1773122fdc"
CHR_EVENT = "df55d475-9a32-457a-9e20-38cf14e853fb"
# Firmware update. Never written to.
CHR_DFU_REQUEST = "b4a53e25-6ec8-42d7-a7ab-63bf9a3ef8ba"
CHR_DFU_RESPONSE = "b99b5002-2914-4d48-bde0-56deba8a3bd9"

ADVERT_NAME = "LE_BWHP"

REQ_NO_PL, REQ_PL = 4619, 37387
RSP_NO_PL, RSP_PL = 4620, 37388
EVT_NO_PL, EVT_PL = 4621, 37389

ERRORS = {
    0: "ok",
    1: "command not available on this model",
    2: "headphones asleep",
    5: "command not supported",
    13: "payload missing or invalid",
}

CMD = {
    "GetAncModeState": (3, 1),          "SetAncModeState": (3, 2),
    "GetVptLevel": (3, 3),              "SetVptLevel": (3, 4),
    "GetVptEnabled": (3, 5),            "SetVptEnabled": (3, 6),
    "GetSoftwareVersion": (2, 1),       "GetDeviceState": (2, 7),
    "GetSleepTimer": (2, 6),            "SetSleepTimer": (2, 5),
    "GetCurrentMode": (2, 11),
    "SetCurrentBass": (4, 23),          "GetCurrentBass": (4, 24),
    "SetCurrentTreble": (4, 25),        "GetCurrentTreble": (4, 26),
    "SetUserEQValues": (4, 41),         "GetUserEQValues": (4, 42),
    "SetUserEQBypass": (4, 43),         "GetUserEQBypass": (4, 44),
    "GetCurrentAudioSource": (4, 12),
    "GetLocalName": (5, 1),             "SetLocalName": (5, 2),
    "GetPairedDevice": (5, 4),          "ConnectDevice": (5, 5),
    "GetCurrentCodec": (5, 6),          "GetPDLSize": (5, 11),
    "DisconnectDevice": (5, 16),        "GetMasterDevice": (5, 20),
    "DeletePairedDeviceList": (5, 13),
    "GetMACAddress": (8, 2),            "GetSerialNumber": (8, 4),
    "GetChargingStatus": (8, 11),       "GetBatteryPercentage": (8, 12),
    "GetCustomButtonMode": (8, 43),     "SetCustomButtonMode": (8, 42),
    "GetWearSensorEnabled": (10, 1),    "SetWearSensorEnabled": (10, 2),
    "GetWearSensorSensitivity": (10, 3), "SetWearSensorSensitivity": (10, 4),
}
# Never send: firmware, factory reset, wiping the whole paired-device list.
FORBIDDEN = {(7, 1), (7, 4), (8, 14), (2, 23), (2, 26)}

CODECS = {0: "no audio", 1: "SBC", 3: "AAC", 5: "aptX",
          7: "aptX HD", 9: "aptX Adaptive"}
SOURCES = {0: "no audio", 2: "Aux", 5: "USB", 7: "A2DP 2"}
BUTTON_MODES = {0: "anc", 1: "voice", 2: "anc+voice"}

EQ_MIN, EQ_MAX = -60, 60

FP_CODES = {}
for _codes, _p in (
    ("FP41319 FP41327 FP41335", "PI3"),
    ("FP41238 FP41246 FP41254", "PI4"),
    ("FP42412 FP42579", "PI5"),
    ("FP43818 FP43826 FP43834 FP43842 FP45640 FP45659 FP45675 FP45683", "PI5s2"),
    ("FP45004 FP45012 FP45020 FP45039 FP45756 FP45764 FP45772 FP45780", "PI6"),
    ("FP42420 FP42560", "PI7"),
    ("FP43761 FP43788 FP43796 FP45691 FP45705 FP45713", "PI7s2"),
    ("FP44962 FP44970 FP44989 FP44997 FP45799 FP45802 FP45810 FP45829 "
     "FP45837 FP45845 FP46531 FP46558 FP46582 FP46590", "PI8"),
    ("FP41173 FP41181", "PX5"),
    ("FP41289 FP41297 FP42714", "PX7"),
    ("FP42927 FP42935 FP42943 FP45853 FP45861", "PX7s2"),
    ("FP44520 FP44539 FP44547 FP44555 FP45721", "PX7s2e"),
    ("FP45330 FP45349 FP45357 FP46604 FP46612", "PX7s3"),
    ("FP42951 FP42978 FP44261 FP44326 FP44563 FP45748", "PX8"),
    ("FP45365 FP45373 FP46620 FP47104 FP47112", "PX8s2"),
):
    for _c in _codes.split():
        FP_CODES[_c] = _p

# ANC wire values differ per product.
PRODUCT_ANC = {
    "PI3": None,
    "PI4": {"off": 1, "low": 2, "high": 3, "auto": 4},
    "PI5": {"off": 1, "on": 3},
    "PI5s2": {"off": 1, "on": 3},
    "PI6": {"off": 0, "on": 1, "passthrough": 2},
    "PI7": {"off": 1, "on": 3, "auto": 4},
    "PI7s2": {"off": 1, "on": 3, "auto": 4},
    "PI8": {"off": 0, "on": 1, "passthrough": 2},
    "PX5": {"off": 1, "low": 2, "high": 3, "auto": 4},
    "PX7": {"off": 1, "low": 2, "high": 3, "auto": 4},
    "PX7s2": {"off": 1, "on": 2, "passthrough": 3},
    "PX7s2e": {"off": 1, "on": 2, "passthrough": 3},
    "PX7s3": {"off": 0, "on": 1, "passthrough": 2},
    "PX8": {"off": 1, "on": 2, "passthrough": 3},
    "PX8s2": {"off": 0, "on": 1, "passthrough": 2},
}
# Equaliser variant per product.
PRODUCT_EQ = {
    "PX7s2": "bass_treble", "PX8": "bass_treble",
    "PI6": "multiband", "PI8": "multiband", "PX6": "multiband",
    "PX7s3": "multiband", "PX8s2": "multiband",
}
# Multipoint capable (two audio connections).
MULTIPOINT = {"PI3", "PI4", "PI6", "PI8", "PX5", "PX6", "PX7",
              "PX7s2", "PX7s2e", "PX7s3", "PX8", "PX8s2"}


def le16(v):
    return bytes([v & 0xFF, (v >> 8) & 0xFF])


def mp_uint(v):
    if 0 <= v <= 0x7F:
        return bytes([v])
    return bytes([0xCC, v & 0xFF])


def mp_int(v):
    if 0 <= v <= 0x7F:
        return bytes([v])
    if -32 <= v < 0:
        return bytes([v + 0x100])
    if -128 <= v <= 127:
        return bytes([0xD0, v & 0xFF])
    return bytes([0xD1]) + struct.pack(">h", v)


def mp_bool(v):
    return bytes([0xC3 if v else 0xC2])


def mp_array(vals):
    if len(vals) > 15:
        raise ValueError("only fixarray implemented")
    return bytes([0x90 | len(vals)]) + b"".join(mp_int(v) for v in vals)


def mp_decode(data):
    v, _ = _mp(data, 0)
    return v


def _mp(b, i):
    if i >= len(b):
        return None, i
    t = b[i]
    i += 1
    if t <= 0x7F:
        return t, i
    if t >= 0xE0:
        return t - 0x100, i
    if 0xA0 <= t <= 0xBF:
        n = t & 0x1F
        return b[i:i + n].decode("utf-8", "replace").rstrip("\x00"), i + n
    if 0x90 <= t <= 0x9F:
        out = []
        for _ in range(t & 0x0F):
            v, i = _mp(b, i)
            out.append(v)
        return out, i
    if 0x80 <= t <= 0x8F:
        out = {}
        for _ in range(t & 0x0F):
            k, i = _mp(b, i)
            v, i = _mp(b, i)
            out[k] = v
        return out, i
    if t == 0xC0:
        return None, i
    if t == 0xC2:
        return False, i
    if t == 0xC3:
        return True, i
    if t == 0xCC:
        return b[i], i + 1
    if t == 0xCD:
        return struct.unpack(">H", b[i:i + 2])[0], i + 2
    if t == 0xCE:
        return struct.unpack(">I", b[i:i + 4])[0], i + 4
    if t == 0xD0:
        return struct.unpack(">b", b[i:i + 1])[0], i + 1
    if t == 0xD1:
        return struct.unpack(">h", b[i:i + 2])[0], i + 2
    if t == 0xD2:
        return struct.unpack(">i", b[i:i + 4])[0], i + 4
    if t == 0xCA:
        return struct.unpack(">f", b[i:i + 4])[0], i + 4
    if t == 0xCB:
        return struct.unpack(">d", b[i:i + 8])[0], i + 8
    if t == 0xD9:
        n = b[i]
        i += 1
        return b[i:i + n].decode("utf-8", "replace").rstrip("\x00"), i + n
    return None, len(b)


def pack(name, payload=b""):
    """Build a request frame for a named command."""
    ns, cmd = CMD[name]
    if (ns, cmd) in FORBIDDEN:
        raise ValueError(f"{name} is blocked")
    size = 4 if not payload else len(payload) + 6
    mtype = REQ_PL if payload else REQ_NO_PL
    out = bytes([size]) + le16(mtype) + bytes([cmd, ns])
    if payload:
        out += le16(len(payload)) + payload
    return out


def unpack(data):
    """Parse a response or event. None when too short."""
    if len(data) < 4:
        return None
    mtype = struct.unpack("<H", data[0:2])[0]
    info = {"type": mtype, "command_id": data[2], "namespace": data[3],
            "error": 0, "payload": None}
    if mtype in (RSP_NO_PL, RSP_PL):
        info["kind"] = "response"
        if len(data) >= 6:
            info["error"] = struct.unpack("<H", data[4:6])[0]
        if mtype == RSP_PL and len(data) > 8:
            info["payload"] = mp_decode(data[8:])
    elif mtype in (EVT_NO_PL, EVT_PL):
        info["kind"] = "event"
        if mtype == EVT_PL and len(data) > 6:
            info["payload"] = mp_decode(data[6:])
    else:
        return None
    for name, (ns, cid) in CMD.items():
        if ns == info["namespace"] and cid == info["command_id"]:
            info["command"] = name
            break
    return info
