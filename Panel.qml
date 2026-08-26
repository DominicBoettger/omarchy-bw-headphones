import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Bar button plus popup for controlling a Bowers & Wilkins headphone.
// The actual BLE work lives in bin/hpd: BlueZ ties discovery and notify
// subscriptions to the caller's D-Bus connection, so a process that ends
// after each command loses both. This panel only talks to bin/hpctl.
Panel {
  id: root
  moduleName: "dob.headphones"
  ipcTarget: "dob.headphones"

  readonly property string binDir: Quickshell.env("HOME")
      + "/.config/omarchy/plugins/dob.headphones/bin"
  readonly property string hpctl: binDir + "/hpctl"

  property var st: ({})
  property bool busy: false
  property string lastError: ""

  readonly property string icon: Model.icon(st)
  readonly property var ancOptions: Model.ancOptions(st)
  readonly property var deviceRows: Model.deviceRows(st)
  readonly property bool hasBassTreble: !!(st && st.eq && st.eq.kind === "bass_treble")
  readonly property bool hasBands: !!(st && st.eq && st.eq.kind === "multiband"
             && st.eq.bands !== undefined)
  readonly property bool writable: !!(st && st.ok && !st.standby)
  readonly property bool reachable: !!(st && st.ok)
  // Only explicit confirmation counts; unknown means unconfigured, so
  // route into the panel never closes.
  readonly property bool configured: !!(st && st.configured === true)
  property var scanResults: []
  property bool scanning: false
  property bool showPicker: false
  readonly property var presets: Model.presets()
  readonly property string activePreset: Model.activePreset(st)

  // While dragging this value wins over the one read back from the device.
  // Otherwise the knob trails the ~0.4s old reply and snaps back.
  property var eqLive: ({})
  function eqValue(key) {
    if (eqLive[key] !== undefined) return eqLive[key]
    return (st && st.eq && typeof st.eq[key] === "number") ? st.eq[key] : 0
  }

  // ---------- Reading state ----------

  // A full refresh also reads firmware, standby timer and the device list,
  // taking about 7 seconds -- far too slow for a live display, so it runs
  // only on open and rarely in the background.
  function refresh(full) {
    if (stateProc.running) return
    stateProc.command = full ? [hpctl, "state", "--refresh", "--compact"]
                             : [hpctl, "poll", "--compact"]
    stateProc.running = true
  }
  function poll() { refresh(false) }

  Process {
    id: stateProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          root.st = JSON.parse(String(text || "{}"))
        } catch (e) {
          root.st = { ok: false, reason: "Response unreadable" }
        }
      }
    }
  }

  // Actions are fire-and-forget; state is reread afterwards, because the
  // device's acknowledgement is only an indication while reading back is
  // the proof.
  Process {
    id: actionProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.busy = false
        var res = {}
        try { res = JSON.parse(String(text || "{}")) } catch (e) {}
        root.lastError = res && res.error ? String(res.error) : ""
        // The daemon verifies set commands by reading back, so its result is
        // more trustworthy than an optimistic guess and available at once.
        // Apply it directly so the display does not lag for seconds.
        if (res && res.identity !== undefined) {
          root.refresh(true)                 // device changed: reread all
          return
        }
        if (res && !res.ok) root.poll()      // guessed wrong -> correct
        if (res && res.ok) {
          var next = JSON.parse(JSON.stringify(root.st || {}))
          if (res.mode !== undefined) next.anc = res.mode
          if (res.bass !== undefined) {
            next.eq = next.eq || {}
            next.eq.bass = res.bass
          }
          if (res.treble !== undefined) {
            next.eq = next.eq || {}
            next.eq.treble = res.treble
          }
          // The device list comes back freshly read on connect, disconnect and
          // forget. Without that it would stay stale until the next full refresh,
          // making the action look like it did nothing.
          if (res.devices !== undefined) next.devices = res.devices
          root.st = next
          if (!eqSend.running) root.eqLive = ({})
        }
        root.poll()
      }
    }
  }

  function scanDevices() {
    if (scanProc.running) return
    root.scanning = true
    root.scanResults = []
    scanProc.command = [hpctl, "scan", "12", "--compact"]
    scanProc.running = true
  }

  function useDevice(identity) {
    root.showPicker = false
    root.scanResults = []
    run(["use", identity])
  }

  Process {
    id: scanProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.scanning = false
        var res = {}
        try { res = JSON.parse(String(text || "{}")) } catch (e) {}
        root.scanResults = (res && res.devices) ? res.devices : []
        if (root.scanResults.length === 0)
          root.lastError = "No B&W headphones in range. "
                         + "Powered on and not connected?"
      }
    }
  }

  function run(args) {
    if (actionProc.running) return
    root.busy = true
    root.lastError = ""
    actionProc.command = [hpctl].concat(args).concat(["--compact"])
    actionProc.running = true
  }

  // Show the new state before the radio round trip finishes: the device
  // switches at once, only the confirmation takes ~0.3s. If the reply
  // disagrees, it is corrected.
  function applyAnc(mode) {
    var next = JSON.parse(JSON.stringify(root.st || {}))
    next.anc = mode
    root.st = next
  }
  function setAnc(mode) {
    applyAnc(mode)
    run(["anc", mode])
  }
  function cycleAnc() {
    var mode = Model.nextAnc(root.st)
    if (mode === "") { run(["anc", "cycle"]); return }
    applyAnc(mode)
    run(["anc", mode])
  }
  // Sliders: remember the target and send only after a short pause. Without
  // that, every mouse move issues a command and most get dropped -- which
  // feels sluggish and makes the knob twitch.
  function nudgeEq(key, v) {
    var live = JSON.parse(JSON.stringify(root.eqLive))
    live[key] = Math.round(v)
    root.eqLive = live
    eqSend.restart()
  }
  function flushEq() {
    if (Object.keys(root.eqLive).length === 0) return
    var args = ["eqset",
                String(root.eqValue("bass")),
                String(root.eqValue("treble"))]
    run(args)
  }
  function applyPreset(preset) {
    var live = {}
    live.bass = preset.bass
    live.treble = preset.treble
    root.eqLive = live
    run(["eqset", String(preset.bass), String(preset.treble)])
  }
  function resetEq() {
    applyPreset({ bass: 0, treble: 0 })
  }
  function toggleDevice(row) {
    run([row.connected ? "disconnect" : "connect", row.mac])
  }

  // Removal cannot be undone -- the device has to pair again afterwards.
  // Hence a confirmation dialog, and never for the currently connected
  // device.
  property var forgetTarget: null
  function askForget(row) {
    root.forgetTarget = row
    forgetDialog.opened = true
  }
  function doForget() {
    if (!root.forgetTarget) return
    run(["forget", root.forgetTarget.mac, "--confirm"])
    root.forgetTarget = null
  }

  Timer { id: eqSend; interval: 180; onTriggered: root.flushEq() }

  // Cheap poll on a timer, full refresh only rarely.
  Timer {
    interval: root.opened ? 3000 : 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.poll()
  }
  Timer {
    interval: 300000
    running: true
    repeat: true
    onTriggered: if (!root.opened) root.refresh(true)
  }

  // Read everything once on open so device list and firmware are current.
  onOpenedChanged: if (opened) refresh(true)

  IpcHandler {
    target: "dob.headphones.anc"
    function cycle(): void { root.cycleAnc() }
    function off(): void { root.setAnc("off") }
    function on(): void { root.setAnc("on") }
    function passthrough(): void { root.setAnc("passthrough") }
  }

  // The bar sizes the slot from these two values. Without them the slot is
  // 0x0 and the widget stays invisible.
  // The slot keeps its width even while the headphones are unreachable: the
  // panel is the only way to pick another device or drop a pairing, and
  // hiding the button would lock that away exactly when it is needed.
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.icon
    // Readable but dimmed while asleep or out of range: the display is
    // right, writing is not. The glyph, not the opacity, says which of the
    // two it is.
    opacity: (root.configured && !root.reachable)
             || (root.st && root.st.standby) ? 0.5 : 1.0
    onPressed: function (b) {
      // Nothing to cycle while the headphones are away, so a right click
      // opens the panel instead -- that is where the reason is written.
      var away = root.configured && !root.reachable
      if (b === Qt.RightButton && !away) root.cycleAnc()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function (direction) { root.switchPanel(direction) }
      onTextKey: function (t) {
        if (t === "n" || t === "N") root.cycleAnc()
        if (t === "r" || t === "R") root.refresh(true)
      }

      Column {
        id: column
        width: parent.width
        spacing: Style.spacing.md

        // ---- Header: name, battery ----
        Row {
          width: parent.width
          spacing: Style.spacing.md

          Text {
            text: (root.st && root.st.name) ? root.st.name : "No headphones"
            color: Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
            width: parent.width - batteryText.width - parent.spacing
            elide: Text.ElideRight
          }
          Text {
            id: batteryText
            text: (root.st && typeof root.st.battery === "number")
                  ? Model.batteryGlyph(root.st) + " " + root.st.battery + "%" : ""
            color: Color.foreground
            opacity: 0.8
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }

        Text {
          width: parent.width
          text: root.lastError !== "" ? root.lastError : Model.statusLine(root.st)
          color: root.lastError !== "" ? Color.accent : Color.foreground
          opacity: root.lastError !== "" ? 1.0 : 0.65
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        PanelSeparator { width: parent.width }

        // ---- Device picker ----
        PanelSectionHeader {
          text: "Select headphones"
          visible: !root.configured || root.showPicker
        }

        Row {
          visible: !root.configured || root.showPicker
          spacing: Style.spacing.md

          Text {
            text: root.scanning ? "󰐷" : "󰍉"      // md-radar / md-magnify
            color: Color.foreground
            opacity: root.scanning ? 0.5 : 0.8
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            anchors.verticalCenter: parent.verticalCenter

            MouseArea {
              anchors.fill: parent
              anchors.margins: -Style.spacing.xs
              enabled: !root.scanning
              cursorShape: Qt.PointingHandCursor
              onClicked: root.scanDevices()
            }
          }
          Text {
            text: root.scanning ? "searching …" : "Search in range"
            color: Color.foreground
            opacity: 0.7
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }
        }

        Repeater {
          model: (!root.configured || root.showPicker) ? root.scanResults : []
          delegate: CursorSurface {
            id: scanRow
            required property var modelData
            width: column.width
            height: Style.spacing.controlHeight
            hasCursor: scanMouse.containsMouse

            MouseArea {
              id: scanMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.useDevice(scanRow.modelData.identity)
            }

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.spacing.md
              anchors.rightMargin: Style.spacing.md
              spacing: Style.spacing.md

              Text {
                text: scanRow.modelData.current ? "●" : "○"
                color: Color.foreground
                opacity: scanRow.modelData.current ? 1.0 : 0.4
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
              Text {
                text: (scanRow.modelData.product || "Unknown model")
                      + "  ·  " + scanRow.modelData.identity
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                width: parent.width - Style.space(70)
                anchors.verticalCenter: parent.verticalCenter
              }
              Text {
                text: scanRow.modelData.rssi !== null
                      ? scanRow.modelData.rssi + " dBm" : ""
                color: Color.foreground
                opacity: 0.45
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
            }
          }
        }

        PanelSeparator {
          width: parent.width
          visible: (!root.configured || root.showPicker) && root.configured
        }

        // ---- Noise cancelling ----
        PanelSectionHeader {
          text: "Noise cancelling"
          visible: root.configured
        }

        ButtonGroup {
          width: parent.width
          visible: root.configured
          enabled: root.writable && root.ancOptions.length > 0
          opacity: enabled ? 1.0 : 0.45
          // {value, label} objects, so the highlight compares the raw mode
          // instead of the translated label.
          options: root.ancOptions
          value: root.st && root.st.anc ? String(root.st.anc) : ""
          onChanged: function (mode) { root.setAnc(mode) }
        }

        // ---- Sound ----
        PanelSeparator {
          width: parent.width
          visible: root.configured && (root.hasBassTreble || root.hasBands)
        }
        PanelSectionHeader {
          text: "Sound"
          visible: root.configured && (root.hasBassTreble || root.hasBands)
        }

        Repeater {
          model: root.hasBassTreble
                 ? [{ key: "bass", label: "Bass" }, { key: "treble", label: "Treble" }]
                 : []
          delegate: Row {
            required property var modelData
            width: column.width
            spacing: Style.spacing.md
            visible: root.hasBassTreble

            Text {
              text: modelData.label
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              width: Style.space(56)
            }
            PanelSlider {
              bar: root.bar
              width: column.width - Style.space(56) - Style.space(76) - 2 * Style.spacing.md
              minimum: root.st && root.st.eq ? root.st.eq.min : -60
              maximum: root.st && root.st.eq ? root.st.eq.max : 60
              step: 5
              integer: true
              enabled: root.writable
              opacity: enabled ? 1.0 : 0.45
              value: root.eqValue(modelData.key)
              onMoved: function (v) { root.nudgeEq(modelData.key, v) }
            }
            Text {
              text: Model.dbLabel(root.eqValue(modelData.key))
              color: Color.foreground
              opacity: 0.75
              horizontalAlignment: Text.AlignRight
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              width: Style.space(76)
            }
          }
        }

        ButtonGroup {
          width: parent.width
          visible: root.hasBassTreble
          enabled: root.writable
          opacity: enabled ? 1.0 : 0.45
          options: root.presets.map(function (p) {
            return { value: p.id, label: p.label }
          })
          value: root.activePreset
          onChanged: function (id) {
            for (var i = 0; i < root.presets.length; i++)
              if (root.presets[i].id === id) root.applyPreset(root.presets[i])
          }
        }

        // ---- Paired devices ----
        PanelSeparator { width: parent.width; visible: root.deviceRows.length > 0 }
        PanelSectionHeader {
          text: {
            if (root.busy) return "Devices – refreshing …"
            return root.st && root.st.multipoint
                   ? "Devices (two connections)" : "Devices"
          }
          visible: root.deviceRows.length > 0
        }

        Repeater {
          model: root.deviceRows
          delegate: CursorSurface {
            id: deviceRow
            required property var modelData
            width: column.width
            height: Style.spacing.controlHeight
            hasCursor: rowMouse.containsMouse
            // Never offered for the connected device: dropping it while it
            // is playing is a
            // surprise nobody wants.
            // The glyph sits above the row's MouseArea and steals its hover.
            // Without the second term it vanishes exactly when you try to
            // hit it.
            property bool forgetHover: false
            readonly property bool showForget: (rowMouse.containsMouse
                                                || forgetHover)
                                               && !modelData.connected
                                               && root.writable

            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              enabled: root.st && root.st.ok
              onClicked: root.toggleDevice(deviceRow.modelData)
            }

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.spacing.md
              anchors.rightMargin: Style.spacing.md
              spacing: Style.spacing.md

              Text {
                text: modelData.connected ? "●" : "○"
                color: Color.foreground
                opacity: modelData.connected ? 1.0 : 0.4
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
              Text {
                text: modelData.label
                color: Color.foreground
                opacity: modelData.connected ? 1.0 : 0.7
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                // room for both the action label and the remove glyph
                width: parent.width - Style.space(118)
                anchors.verticalCenter: parent.verticalCenter
              }
              Text {
                text: modelData.connected ? "disconnect" : "connect"
                color: Color.foreground
                opacity: 0.5
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }

              // Two separate click targets per row: the row connects or
              // disconnects, as labelled beside it, and this glyph removes.
              // Both labels stay visible so the display never contradicts
              // the behaviour.
              // Not a PanelActionButton: that carries its own hover fill,
              // which would overlap the row highlight.
              Text {
                id: forgetGlyph
                visible: deviceRow.showForget
                text: "󰅖"        // md-close
                color: forgetMouse.containsMouse ? Color.accent
                                                 : Color.foreground
                opacity: forgetMouse.containsMouse ? 1.0 : 0.55
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter

                MouseArea {
                  id: forgetMouse
                  anchors.fill: parent
                  anchors.margins: -Style.spacing.xs   // slightly larger hit area
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onContainsMouseChanged: deviceRow.forgetHover = containsMouse
                  onClicked: root.askForget(deviceRow.modelData)
                }
              }
            }

          }
        }

        // ---- Footer ----
        PanelSeparator { width: parent.width }
        Text {
          width: parent.width
          text: Model.footerLine(root.st)
          color: Color.foreground
          opacity: 0.5
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
          visible: root.configured
        }

        Text {
          visible: root.configured
          text: root.showPicker ? "Close selection"
                                : "Select other headphones"
          color: pickerToggle.containsMouse ? Color.accent : Color.foreground
          opacity: pickerToggle.containsMouse ? 1.0 : 0.5
          font.family: Style.font.family
          font.pixelSize: Style.font.caption

          MouseArea {
            id: pickerToggle
            anchors.fill: parent
            anchors.margins: -Style.spacing.xs
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              root.showPicker = !root.showPicker
              if (root.showPicker && root.scanResults.length === 0)
                root.scanDevices()
            }
          }
        }
      }
    }
    ConfirmDialog {
      id: forgetDialog
      anchors.fill: parent
      z: 100
      message: root.forgetTarget
               ? "Remove pairing with \"" + root.forgetTarget.label
                 + "\"?\nThe device will have to pair again."
               : ""
      cancelText: "Cancel"
      confirmText: "Remove"
      onConfirmed: { forgetDialog.opened = false; root.doForget() }
      onCanceled: { forgetDialog.opened = false; root.forgetTarget = null }
    }
  }
}
