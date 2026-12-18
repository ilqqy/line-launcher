import QtQuick
import Quickshell
import "entries.js" as Entries

// The results list: a section header, then one row per result -- icon and
// name -- with a single rounded highlight that glides between rows. It shows `entries` in the order given and reports rows by index.
Item {
    id: root

    property var entries: []
    property int selectedIndex: -1
    property bool confirming: false
    property bool showIcons: true
    property string title: ""

    signal rowHovered(int index, point scenePos)
    signal rowClicked(int index)

    readonly property real step: Theme.rowHeight + Theme.rowSpacing

    // Where row 0 sits in `list.contentItem` coordinates. A ListView backed by
    // an incremental model (ScriptModel) may shift `originY` as rows are
    // inserted or removed, so row 0 is not guaranteed to stay at y = 0; every
    // row-based coordinate anchors here instead.
    readonly property real firstRowY: list.originY + (list.headerItem ? list.headerItem.height : 0)

    readonly property alias view: list
    // Exposed for tests.
    readonly property alias highlightItem: highlight

    ListView {
        id: list

        anchors.fill: parent
        anchors.topMargin: Theme.listPaddingY
        anchors.bottomMargin: Theme.listPaddingY
        spacing: Theme.rowSpacing
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        cacheBuffer: Theme.rowHeight * 6
        reuseItems: true

        // Diffed by identity, so a keystroke that keeps a result in the list
        // keeps its delegate -- and its loaded icon -- too.
        model: ScriptModel {
            values: root.entries
        }

        // Scrolls with the rows. The header sits at `list.originY`, directly
        // above row 0 (`firstRowY`).
        header: Item {
            width: list.width
            height: root.entries.length > 0 && root.title !== "" ? Theme.sectionHeight : 0

            Text {
                x: Theme.rowPaddingX
                width: parent.width - 2 * Theme.rowPaddingX
                height: parent.height
                visible: parent.height > 0
                verticalAlignment: Text.AlignVCenter

                text: root.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textSecondary
                font.family: Theme.uiFont
                font.pixelSize: Theme.sectionFontSize
                font.weight: Theme.sectionFontWeight
            }
        }

        delegate: Item {
            id: row

            required property var modelData
            required property int index
            readonly property bool selected: row.index === root.selectedIndex
            readonly property bool armed: row.selected && root.confirming

            // cacheBuffer builds rows below the fold ahead of a scroll. Their
            // icons wait until the row is on screen: the image loader serves
            // the newest request first, so they would otherwise load ahead of
            // the icons that are actually visible.
            readonly property bool iconActive: {
                const top = root.firstRowY + row.index * root.step;
                return top < list.contentY + list.height && top + Theme.rowHeight > list.contentY;
            }
            // Exposed for tests.
            readonly property var iconItem: icon.item

            width: list.width
            height: Theme.rowHeight

            // Not built at all for piped lines, which have no icons to look up.
            Loader {
                id: icon

                active: root.showIcons
                x: Theme.rowPaddingX
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.rowIconSize
                height: Theme.rowIconSize

                sourceComponent: AppIcon {
                    size: Theme.rowIconSize
                    active: row.iconActive
                    name: Entries.iconFor(row.modelData, Theme.commandIcon)
                    label: row.modelData ? row.modelData.name : ""
                }
            }

            Loader {
                id: preview
                x: Theme.rowPaddingX
                anchors.verticalCenter: parent.verticalCenter
                width: 44
                height: 32
                readonly property string imageId: row.modelData?.imageId || ""
                active: imageId !== "" && row.iconActive && row.visible && Config.dmenuMode
                sourceComponent: ClipboardPreview { imageId: preview.imageId }
            }

            Text {
                anchors.left: preview.imageId ? preview.right : root.showIcons ? icon.right : parent.left
                anchors.leftMargin: root.showIcons || preview.imageId ? Theme.rowIconGap : Theme.rowPaddingX
                anchors.right: accessory.visible ? accessory.left : parent.right
                anchors.rightMargin: Theme.rowPaddingX + (accessory.visible ? Theme.searchGap : 0)
                anchors.verticalCenter: parent.verticalCenter

                text: row.modelData ? row.modelData.name : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: row.armed ? Theme.danger : Theme.textPrimary
                font.family: Theme.uiFont
                font.pixelSize: Theme.rowFontSize
            }

            Text {
                id: accessory

                visible: text !== ""
                anchors.right: parent.right
                anchors.rightMargin: Theme.rowPaddingX + 2
                anchors.verticalCenter: parent.verticalCenter

                // Only an action waiting for its second Enter says anything here.
                text: row.armed ? qsTr("Press Enter to confirm") : ""
                textFormat: Text.PlainText
                color: Theme.danger
                font.family: Theme.uiFont
                font.pixelSize: Theme.accessoryFontSize
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onPositionChanged: mouse => {
                    if (!row.selected) root.rowHovered(row.index, mapToItem(null, mouse.x, mouse.y));
                }
                onClicked: root.rowClicked(row.index)
            }
        }
    }

    // ----------------------------------------------------------- highlight

    // Lives in the list's content so it scrolls with the rows.
    Rectangle {
        id: highlight

        parent: list.contentItem
        z: -1

        Spring {
            id: highlightMotion
            target: Math.max(0, root.selectedIndex) * root.step
            response: Theme.selectionResponse
            enabled: root.glide && root.visible
        }
        y: root.firstRowY + Config.snap(highlightMotion.value)
        width: list.width
        height: Theme.rowHeight
        radius: Theme.radiusRow
        color: root.confirming ? Theme.dangerFill : Theme.selectionFill
        opacity: root.selectedIndex >= 0 && root.selectedIndex < list.count ? 1 : 0

        Behavior on color {
            ColorAnimation { duration: Theme.hoverDuration }
        }
    }

    // A new result set is a new page, not a move: the highlight lands on its
    // row and the scroll returns to the top without travelling.
    property bool glide: true
    property bool scrollResetPending: false

    onEntriesChanged: root.resetScroll()

    function resetScroll() {
        root.glide = false;
        scroller.enabled = false;
        list.positionViewAtBeginning();
        // `onEntriesChanged` can fire before ScriptModel updates the ListView
        // and shifts `originY` (e.g. empty -> non-empty or a scrolled filter
        // shrink), so re-pin once the model update has landed.
        root.scrollResetPending = true;
        Qt.callLater(root.finishScrollReset);
    }

    function finishScrollReset() {
        if (root.scrollResetPending) {
            root.scrollResetPending = false;
            list.positionViewAtBeginning();
            if (root.selectedIndex > 0) list.positionViewAtIndex(root.selectedIndex, ListView.Contain);
        }
        root.glide = true;
    }

    Spring {
        id: scroller
        enabled: false
        response: Theme.selectionResponse
        onValueChanged: if (enabled) list.contentY = Config.snap(value)
    }

    Connections {
        target: list
        function onMovementStarted() { scroller.enabled = false; }
    }

    // Scroll just enough to bring a row fully into view; the first row brings
    // the header with it. Called for keyboard moves only; a hovered row is
    // already where the pointer is.
    function reveal(index: int) {
        if (index < 0) return;

        if (index > 0) root.scrollResetPending = false;

        const rowTop = root.firstRowY + index * root.step;
        const top = index === 0 ? list.originY : rowTop;
        const bottom = rowTop + Theme.rowHeight;
        const maxY = Math.max(list.originY, list.originY + list.contentHeight - list.height);

        let y = scroller.moving ? scroller.target : list.contentY;
        if (top < y) y = top;
        else if (bottom > y + list.height) y = bottom - list.height;
        y = Math.max(list.originY, Math.min(maxY, y));
        if (!scroller.moving) {
            if (Math.abs(y - list.contentY) < 0.5) return;
            scroller.enabled = false;
            scroller.target = list.contentY;
            scroller.settle();
            scroller.enabled = true;
        }
        scroller.target = y;
    }
}
