// Pure logic for the headphones panel. No QML state, so it stays testable and
// Panel.qml is left with presentation only.

// Bar glyph by ANC mode.
//
// Ear family rather than a shield: this is about hearing, not protection --
// a shield reads as firewall or antivirus. Deliberately not the headphones
// family either, because omarchy.audio already uses md-headphones for
// headphone output and two similar symbols side by side confuse. The one
// exception is the out-of-range glyph: unreachable headphones are not the
// audio output either, so the two never sit next to each other.
//
// Code points resolved by glyph name from the font, never guessed:
//   󰩅  md-ear_hearing_off  U+F0A45
//   󰞍  md-waves            U+F078D
//   󰟅  md-ear_hearing      U+F07C5
//   󰍉  md-magnify          U+F0349
//   󰟎  md-headphones_off   U+F07CE
function icon(state) {
  // Unknown (daemon not up yet) counts as unconfigured, so the magnifier
  // shows and the route into the panel never closes.
  if (state && state.ok) {
    switch (state.anc) {
      case "on":
      case "high":
      case "low":
      case "auto": return "󰩅"   // ear crossed out: outside blocked
      case "passthrough": return "󰞍"  // waves: outside piped through
      default: return "󰟅"             // ear open: outside audible
    }
  }
  // Configured but unreachable: crossed-out headphones, dimmed by the
  // caller. An empty slot would take the panel -- and with it the
  // device picker -- out of reach until the headphones come back.
  return (state && state.configured === true) ? "󰟎" : "󰍉"
}

// Battery lives in the panel only. In the bar it would overflow the 27px
// icon slot and overlap the neighbouring symbols.
function barLabel(state) {
  return ""
}

function ancLabel(mode) {
  switch (mode) {
    case "off": return "Off"
    case "on": return "ANC"
    case "passthrough": return "Ambient"
    case "auto": return "Auto"
    case "low": return "Low"
    case "high": return "High"
    default: return mode || "?"
  }
}

// Options for the ButtonGroup, in a sensible order rather than alphabetical.
function ancOptions(state) {
  var order = ["off", "low", "on", "high", "auto", "passthrough"]
  var supported = (state && state.ancSupported) || []
  var out = []
  for (var i = 0; i < order.length; i++)
    if (supported.indexOf(order[i]) >= 0)
      out.push({ value: order[i], label: ancLabel(order[i]) })
  return out
}

// Next mode in the same order the daemon uses. The UI needs this to switch
// immediately instead of waiting for the radio round trip.
function nextAnc(state) {
  var order = ["off", "on", "passthrough", "auto", "low", "high"]
  var supported = (state && state.ancSupported) || []
  var seq = order.filter(function (m) { return supported.indexOf(m) >= 0 })
  if (seq.length === 0) return ""
  var i = seq.indexOf(state && state.anc)
  return i < 0 ? seq[0] : seq[(i + 1) % seq.length]
}

// Wire values are tenths of a decibel.
function dbLabel(value) {
  if (typeof value !== "number") return "–"
  var db = value / 10
  var sign = db > 0 ? "+" : (db < 0 ? "−" : "")
  return sign + Math.abs(db).toFixed(1) + " dB"
}

function statusLine(state) {
  if (!state || !state.ok)
    return state && state.reason ? state.reason : "Not connected"
  if (state.standby) return "Asleep – wear them or start audio"
  var bits = []
  if (state.codec && state.codec !== "kein Audio" && state.codec !== "no audio")
    bits.push(state.codec)
  if (bits.length === 0) bits.push("No audio")
  return bits.join(" · ")
}

function footerLine(state) {
  if (!state || !state.ok) return ""
  var bits = []
  if (state.firmware) bits.push("Firmware " + shortFirmware(state.firmware))
  if (typeof state.sleepTimer === "number")
    bits.push("Standby " + state.sleepTimer + " min")
  if (state.product) bits.push(state.product)
  return bits.join(" · ")
}

// '0.0.0(19.0.7.0)' -> '19.0.7.0'
function shortFirmware(raw) {
  var m = /\(([^)]+)\)/.exec(String(raw || ""))
  return m ? m[1] : String(raw || "")
}

// Device list: connected first, empty names shown as the address.
function deviceRows(state) {
  var list = (state && state.devices) || []
  var out = []
  for (var i = 0; i < list.length; i++) {
    var d = list[i]
    out.push({
      mac: d.mac,
      label: (d.name && d.name.length > 0) ? d.name : d.mac,
      connected: !!d.connected
    })
  }
  out.sort(function (a, b) {
    if (a.connected !== b.connected) return a.connected ? -1 : 1
    return a.label.localeCompare(b.label)
  })
  return out
}

function batteryGlyph(state) {
  if (!state || typeof state.battery !== "number") return ""
  if (state.charging) return "󰂄"
  var p = state.battery
  if (p >= 90) return "󰁹"
  if (p >= 60) return "󰂁"
  if (p >= 30) return "󰁾"
  return "󰁺"
}

// Sound presets for bass/treble devices. Values are tenths of a decibel in
// the range -60..60, so -6.0 to +6.0 dB.
//
// Bass/treble variant only. Multiband devices deliberately get none, because
// they cannot be verified here and guessed band values would be worse than
// no preset at all. Labels are kept short so five buttons fit one row.
function presets() {
  return [
    { id: "flat",   label: "Flat",   bass:   0, treble:   0 },
    { id: "bass",   label: "Bass",   bass:  40, treble:   0 },
    { id: "voice",  label: "Voice",  bass: -20, treble:  25 },
    { id: "warm",   label: "Warm",   bass:  20, treble: -20 },
    { id: "bright", label: "Bright", bass:   0, treble:  35 }
  ]
}

// Which preset matches the current sound? "" when none does.
function activePreset(state) {
  var eq = state && state.eq
  if (!eq || eq.kind !== "bass_treble") return ""
  var list = presets()
  for (var i = 0; i < list.length; i++)
    if (list[i].bass === eq.bass && list[i].treble === eq.treble)
      return list[i].id
  return ""
}
