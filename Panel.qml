import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.boyoyooo.proxmarchy"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  property bool spinning: false

  readonly property var    guests:    hostWidget ? hostWidget.guests : []
  readonly property string errorText: hostWidget ? hostWidget.errorText : ""
  readonly property bool   fetching:  hostWidget ? hostWidget.fetching === true : false
  readonly property string title:
    hostWidget ? (hostWidget.clusterLabel || hostWidget.endpoint) : "Proxmox"

  readonly property var    hostStatus: hostWidget ? hostWidget.hostStatus : null

  readonly property string sshUser:    hostWidget ? hostWidget.sshUser : "root"
  readonly property var    spiceVms:   hostWidget ? hostWidget.spiceVms : []
  readonly property string terminalCmd: hostWidget ? hostWidget.terminalCmd : "xdg-terminal-exec"
  readonly property string browserCmd:  hostWidget ? hostWidget.browserCmd : "chromium"

  readonly property string actionScriptPath:
    Qt.resolvedUrl("bin/pve-action.sh").toString().replace(/^file:\/\//, "")
  readonly property string consoleScriptPath:
    Qt.resolvedUrl("bin/pve-console.sh").toString().replace(/^file:\/\//, "")

  // vmid+action pairs awaiting a confirming second click, cleared after 3s
  property var pendingConfirm: ({})

  function confirmKey(vmid, action) { return vmid + ":" + action }

  function requestAction(guest, action) {
    if (actionProc.running) return
    var destructive = (action === "stop" || action === "reboot" || action === "shutdown")
    var key = root.confirmKey(guest.vmid, action)
    if (destructive && !root.pendingConfirm[key]) {
      var pc = root.pendingConfirm
      pc[key] = true
      root.pendingConfirm = pc
      confirmResetTimer.restart()
      return
    }
    root.pendingConfirm = ({})
    actionProc.command = [root.actionScriptPath, root.hostWidget.endpoint,
                           root.hostWidget.actionCredentialsFile, root.hostWidget.caBundle,
                           guest.type, guest.node, String(guest.vmid), action]
    actionProc.running = true
  }

  function sshHost() {
    var m = (hostWidget ? hostWidget.endpoint : "").match(/^https:\/\/([^:/]+)/)
    return m ? m[1] : ""
  }

  function openHostTerminal() {
    if (hostTerminalProc.running) return
    hostTerminalProc.command = [root.terminalCmd, "--", "ssh", "-t", root.sshUser + "@" + root.sshHost()]
    hostTerminalProc.running = true
  }

  Process {
    id: hostTerminalProc
    running: false
  }

  function openConsole(guest) {
    if (consoleProc.running) return
    var spice = (root.spiceVms || []).indexOf(guest.vmid) !== -1 ? "1" : "0"
    consoleProc.command = [root.consoleScriptPath, root.hostWidget.endpoint, root.sshUser,
                            guest.type, String(guest.vmid), guest.name, guest.node, spice,
                            root.terminalCmd, root.browserCmd]
    consoleProc.running = true
  }

  Timer {
    id: confirmResetTimer
    interval: 3000
    onTriggered: root.pendingConfirm = ({})
  }

  Timer {
    id: refreshAfterAction
    interval: 1200
    onTriggered: if (root.hostWidget) root.hostWidget.refresh()
  }

  Process {
    id: actionProc
    running: false
    stdout: StdioCollector {
      onStreamFinished: refreshAfterAction.restart()
    }
  }

  Process {
    id: consoleProc
    running: false
  }

  readonly property real colOs:      Style.space(16)
  readonly property real colName:    Style.space(150)
  readonly property real colCpu:     Style.space(28)
  readonly property real colMem:     Style.space(72)
  readonly property real colActions: Style.space(150)

  onFetchingChanged: {
    if (root.fetching) {
      root.spinning = true
      spinFloor.restart()
    }
  }

  Timer {
    id: spinFloor
    interval: 500
    onTriggered: root.spinning = false
  }

  function open()  { root.controller.show() }
  function close() { root.controller.hide() }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.hostWidget || root, direction)
    return false
  }

  function gib(bytes)      { return (bytes / 1073741824).toFixed(1) }
  function gibRound(bytes) { return Math.round(bytes / 1073741824) }

  function osGlyph(g) {
    if (g.type === "lxc") return "󰆧"
    var o = String(g.ostype || "")
    if (o.indexOf("win") === 0 || o.indexOf("w2k") === 0) return "󰍲"
    if (o === "l26" || o === "l24") return "󰌽"
    return "󰋙"
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(560))
    contentHeight: panel.fittedContentHeight(content.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function (direction) { root.switchPanel(direction) }

      Column {
        id: content
        width: parent.width
        spacing: Style.space(4)
        opacity: root.spinning ? 0.6 : 1.0

        Behavior on opacity {
          NumberAnimation { duration: 120 }
        }

        Text {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.title
          color: root.barForeground
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.title + 6
          font.bold: true
          elide: Text.ElideMiddle
        }

        // Host-level summary (CPU/RAM/disk of the PVE node itself) — kept
        // visually distinct (bordered card + icon + label) from the plain
        // guest rows below so it's never mistaken for a VM/LXC entry.
        Rectangle {
          width: parent.width
          visible: root.hostStatus !== null
          height: Math.max(hostRow.implicitHeight, hostButtonsRow.implicitHeight) + Style.space(16)
          radius: Style.cornerRadius
          color: Util.alpha(root.barForeground, 0.08)
          border.width: 1
          border.color: Util.alpha(root.barForeground, 0.3)

          Row {
            id: hostButtonsRow
            anchors.right: parent.right
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)

            PanelActionButton {
              id: hostTerminalBtn
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰆍"
              tooltipText: "Terminal on host"
              foreground: root.barForeground
              fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
              fontSize: Style.font.icon + 6
              onClicked: root.openHostTerminal()
            }

            PanelActionButton {
              id: refreshBtn
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰑐"
              tooltipText: "Refresh"
              foreground: root.barForeground
              fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
              fontSize: Style.font.icon + 6
              onClicked: if (root.hostWidget) root.hostWidget.refresh()

              RotationAnimator {
                target: refreshBtn
                from: 0
                to: 360
                duration: 700
                loops: Animation.Infinite
                running: root.spinning
                onRunningChanged: if (!running) refreshBtn.rotation = 0
              }
            }
          }

          Row {
            id: hostRow
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(18)

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: "󰒋"
              color: root.barForeground
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: root.hostStatus
                ? "CPU " + Math.round(root.hostStatus.cpu * 100) + "%" : ""
              color: root.barForeground
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: root.hostStatus
                ? "RAM " + root.gib(root.hostStatus.mem_used) + "/"
                  + root.gibRound(root.hostStatus.mem_total) + " Go" : ""
              color: root.barForeground
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: root.hostStatus
                ? "Disk " + root.gib(root.hostStatus.disk_used) + "/"
                  + root.gibRound(root.hostStatus.disk_total) + " Go" : ""
              color: root.barForeground
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }
          }
        }

        Row {
          width: parent.width
          spacing: Style.space(8)
          visible: root.guests.length > 0

          Item { width: root.colOs; height: 1 }

          Text {
            width: root.colName
            text: "guest"
            color: root.barForeground
            opacity: 0.85
            font.bold: true
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.body
          }

          Item { width: Style.space(16); height: 1 }

          Text {
            width: root.colCpu
            horizontalAlignment: Text.AlignRight
            text: "cpu"
            color: root.barForeground
            opacity: 0.85
            font.bold: true
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.body
          }

          Item { width: Style.space(16); height: 1 }

          Text {
            width: root.colMem
            horizontalAlignment: Text.AlignHCenter
            text: "memory"
            color: root.barForeground
            opacity: 0.85
            font.bold: true
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.body
          }

          Item { width: Style.space(20); height: 1 }

          Text {
            width: root.colActions
            horizontalAlignment: Text.AlignHCenter
            text: "actions"
            color: root.barForeground
            opacity: 0.85
            font.bold: true
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.body
          }
        }

        Text {
          width: parent.width
          visible: root.errorText !== ""
          text: root.errorText
          color: root.barForeground
          opacity: 0.7
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }

        Repeater {
          model: root.guests

          Row {
            width: content.width
            spacing: Style.space(8)

            Text {
              width: root.colOs
              anchors.verticalCenter: parent.verticalCenter
              text: root.osGlyph(modelData)
              color: root.barForeground
              opacity: modelData.status === "running" ? 0.8 : 0.3
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            Text {
              width: root.colName
              text: modelData.name + " (" + modelData.vmid + ")"
              color: root.barForeground
              opacity: modelData.status === "running" ? 1.0 : 0.5
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
              elide: Text.ElideRight

              MouseArea {
                id: nameArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
              }

              PanelToolTip {
                visible: nameArea.containsMouse
                text: modelData.name + " (" + modelData.vmid + ")"
              }
            }

            Item { width: Style.space(16); height: 1 }

            Text {
              width: root.colCpu
              horizontalAlignment: Text.AlignRight
              text: modelData.status === "running"
                ? Math.round(modelData.cpu * 100) + "%" : "—"
              color: root.barForeground
              opacity: 0.7
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            Item { width: Style.space(16); height: 1 }

            Text {
              width: root.colMem
              horizontalAlignment: Text.AlignRight
              text: modelData.status === "running"
                ? root.gib(modelData.mem) + "/" + root.gibRound(modelData.maxmem) + " Go"
                : modelData.node
              color: root.barForeground
              opacity: 0.7
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            Item { width: Style.space(20); height: 1 }

            Item {
              width: root.colActions
              height: actionsRow.implicitHeight

              Row {
                id: actionsRow
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)

                readonly property bool running: modelData.status === "running"
              readonly property bool shutdownConfirming:
                root.pendingConfirm[root.confirmKey(modelData.vmid, "shutdown")] === true
              readonly property bool stopConfirming:
                root.pendingConfirm[root.confirmKey(modelData.vmid, "stop")] === true
              readonly property bool rebootConfirming:
                root.pendingConfirm[root.confirmKey(modelData.vmid, "reboot")] === true

              PanelActionButton {
                visible: !parent.running
                iconText: "󰐊"
                tooltipText: "Start"
                foreground: root.barForeground
                fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                onClicked: root.requestAction(modelData, "start")
              }
              PanelActionButton {
                visible: parent.running
                iconText: parent.shutdownConfirming ? "󰜺" : "󰐥"
                tooltipText: parent.shutdownConfirming ? "Confirm graceful shutdown?" : "Shutdown (graceful)"
                foreground: root.barForeground
                hoverColor: parent.shutdownConfirming ? Color.urgent : root.barForeground
                fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                onClicked: root.requestAction(modelData, "shutdown")
              }
              PanelActionButton {
                visible: parent.running
                iconText: parent.stopConfirming ? "󰜺" : "󰓛"
                tooltipText: parent.stopConfirming ? "Confirm forced stop?" : "Stop (forced)"
                foreground: root.barForeground
                hoverColor: parent.stopConfirming ? Color.urgent : root.barForeground
                fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                onClicked: root.requestAction(modelData, "stop")
              }
              PanelActionButton {
                visible: parent.running
                iconText: parent.rebootConfirming ? "󰜺" : "󰜉"
                tooltipText: parent.rebootConfirming ? "Confirm reboot?" : "Reboot"
                foreground: root.barForeground
                hoverColor: parent.rebootConfirming ? Color.urgent : root.barForeground
                fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                onClicked: root.requestAction(modelData, "reboot")
              }
              PanelActionButton {
                visible: parent.running
                iconText: "󰆍"
                tooltipText: "Console"
                foreground: root.barForeground
                fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
                onClicked: root.openConsole(modelData)
              }
              }
            }
          }
        }
      }
    }
  }
}
