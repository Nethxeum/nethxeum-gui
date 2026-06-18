// Copyright (c) 2026, The Nethxeum Project
//
// All rights reserved.
//
// Redistribution and use in source and binary forms, with or without modification, are
// permitted provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice, this list of
//    conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above copyright notice, this list
//    of conditions and the following disclaimer in the documentation and/or other
//    materials provided with the distribution.
//
// 3. Neither the name of the copyright holder nor the names of its contributors may be
//    used to endorse or promote products derived from this software without specific
//    prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF
// MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL
// THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
// STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF
// THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

import QtQuick 2.9
import QtQuick.Controls 1.4
import QtQuick.Layouts 1.1
import QtQuick.Dialogs 1.2
import "../components" as NethxeumComponents
import "../components/effects/" as NethxeumEffects
import NethxeumComponents.Clipboard 1.0
import NethxeumComponents.NetworkType 1.0
import "../js/Utils.js" as Utils

Rectangle {
    id: root
    color: "transparent"
    property alias panelHeight: mainLayout.height

    // Daemon RPC endpoint
    property string rpcUrl: {
        var port = appWindow.getDefaultDaemonRpcPort(appWindow.persistentSettings.nettype);
        return "http://127.0.0.1:" + port + "/json_rpc";
    }
    property string restUrl: {
        var port = appWindow.getDefaultDaemonRpcPort(appWindow.persistentSettings.nettype);
        return "http://127.0.0.1:" + port;
    }

    // Network stats
    property int bcHeight: 0
    property int bcTargetHeight: 0
    property string topBlockHash: ""
    property int difficulty: 0
    property int cumulativeDifficulty: 0
    property int txPoolSize: 0
    property int altBlocksCount: 0
    property int outgoingConnections: 0
    property int incomingConnections: 0
    property double hashrate: 0
    property string version: ""
    property string netType: ""
    property bool isSynchronized: false

    // Search
    property string searchType: "block" // "block", "transaction"
    property string searchInput: ""
    property var searchResult: ({})

    // Block details
    property var currentBlock: ({})
    property var currentBlockHeader: ({})
    property var currentBlockTxs: []

    // Transaction details
    property var currentTx: ({})
    property bool searching: false
    property string statusMessage: ""
    property bool errorState: false

    Clipboard { id: clipboard }

    function rpcCall(method, params, callback) {
        var body = JSON.stringify({
            jsonrpc: "2.0",
            id: "0",
            method: method,
            params: params || {}
        });
        network.rpc(root.rpcUrl, body, function(url, response, error) {
            if (error && error !== "") {
                callback({error: "RPC error: " + error});
                return;
            }
            try {
                var obj = JSON.parse(response);
                if (obj.error) {
                    callback({error: obj.error.message || JSON.stringify(obj.error)});
                    return;
                }
                callback(obj.result || {});
            } catch (e) {
                callback({error: "Failed to parse response: " + e});
            }
        });
    }

    function restCall(endpoint, body, callback) {
        var url = root.restUrl + endpoint;
        network.rpc(url, JSON.stringify(body), function(url, response, error) {
            if (error && error !== "") {
                callback({error: "RPC error: " + error});
                return;
            }
            try {
                var obj = JSON.parse(response);
                // Daemon REST endpoints return status field, not error
                if (obj.status && obj.status !== "OK") {
                    callback({error: "Daemon error: " + (obj.reason || obj.status)});
                    return;
                }
                callback(obj);
            } catch (e) {
                callback({error: "Failed to parse response: " + e});
            }
        });
    }

    function updateNetworkStats() {
        rpcCall("get_info", {}, function(result) {
            if (result.error) {
                root.statusMessage = qsTr("Cannot connect to daemon. Is nethxeumd running?") + translationManager.emptyString;
                root.errorState = true;
                return;
            }
            root.errorState = false;
            root.bcHeight = result.height || 0;
            root.bcTargetHeight = result.target_height || 0;
            root.topBlockHash = result.top_block_hash || "";
            root.difficulty = result.difficulty || 0;
            root.txPoolSize = result.tx_pool_size || 0;
            root.altBlocksCount = result.alt_blocks_count || 0;
            root.outgoingConnections = result.outgoing_connections_count || 0;
            root.incomingConnections = result.incoming_connections_count || 0;
            root.version = result.version || "";
            root.netType = result.nettype || "";
            root.isSynchronized = result.synchronized || false;

            // Calculate network hashrate from difficulty
            if (result.difficulty > 0) {
                root.hashrate = result.difficulty / 120; // 120s block time
            }

            root.statusMessage = "";
        });
    }

    function searchBlock(query) {
        root.searching = true;
        root.statusMessage = qsTr("Searching...") + translationManager.emptyString;
        root.errorState = false;

        // Try by height first (if query is a number)
        var height = parseInt(query);
        if (!isNaN(height) && height.toString() === query.trim()) {
            rpcCall("get_block", {height: height}, function(result) {
                if (result.error) {
                    root.statusMessage = qsTr("Block not found at height ") + query + translationManager.emptyString;
                    root.errorState = true;
                    root.searching = false;
                    return;
                }
                processBlockResult(result);
            });
        } else {
            // Try by hash
            rpcCall("get_block", {hash: query.trim()}, function(result) {
                if (result.error) {
                    root.statusMessage = qsTr("Block not found with hash ") + query + translationManager.emptyString;
                    root.errorState = true;
                    root.searching = false;
                    return;
                }
                processBlockResult(result);
            });
        }
    }

    function searchTransaction(txHash) {
        root.searching = true;
        root.statusMessage = qsTr("Searching transaction...") + translationManager.emptyString;
        root.errorState = false;

        restCall("/gettransactions", {txs_hashes: [txHash.trim()]}, function(result) {
            if (result.error) {
                root.statusMessage = qsTr("Error: ") + result.error + translationManager.emptyString;
                root.errorState = true;
                root.searching = false;
                return;
            }
            if (!result.txs || result.txs.length === 0 || result.missed_tx) {
                root.statusMessage = qsTr("Transaction not found") + translationManager.emptyString;
                root.errorState = true;
                root.searching = false;
                return;
            }

            var tx = result.txs[0];

            // Decode the transaction JSON
            try {
                if (tx.as_json) {
                    var txJson = JSON.parse(tx.as_json);
                    root.currentTx = {
                        hash: tx.tx_hash || txHash,
                        version: txJson.version || "?",
                        unlockTime: txJson.unlock_time || 0,
                        inputs: txJson.vin ? txJson.vin.length : 0,
                        outputs: txJson.vout ? txJson.vout.length : 0,
                        blockHeight: tx.block_height || 0,
                        blockTimestamp: tx.block_timestamp || 0,
                        fee: tx.fee || 0,
                        extra: txJson.extra || [],
                        ringSize: txJson.vin ? txJson.vin.reduce(function(sum, vin) {
                            return sum + (vin.key ? (vin.key.key_offsets ? vin.key.key_offsets.length : 0) : 0);
                        }, 0) : 0,
                        asHex: tx.as_hex || ""
                    };

                    // Get block header to show when this tx was mined
                    if (tx.block_height > 0) {
                        rpcCall("get_block_header_by_height", {height: tx.block_height}, function(headerResult) {
                            if (!headerResult.error && headerResult.block_header) {
                                root.currentTx.blockTime = headerResult.block_header.timestamp || 0;
                            }
                            root.searching = false;
                        });
                    } else {
                        root.searching = false;
                    }
                } else {
                    root.currentTx = {
                        hash: tx.tx_hash || txHash,
                        blockHeight: tx.block_height || 0,
                        blockTimestamp: tx.block_timestamp || 0,
                        fee: tx.fee || 0,
                        asHex: tx.as_hex || ""
                    };
                    root.searching = false;
                }
            } catch (e) {
                root.currentTx = {
                    hash: tx.tx_hash || txHash,
                    blockHeight: tx.block_height || 0,
                    blockTimestamp: tx.block_timestamp || 0,
                    asHex: tx.as_hex || ""
                };
                root.searching = false;
            }
        });
    }

    function processBlockResult(result) {
        if (result.error) {
            root.statusMessage = result.error;
            root.errorState = true;
            root.searching = false;
            return;
        }

        try {
            var blockJson = JSON.parse(result.json);
            root.currentBlockHeader = result.block_header || {};
            root.currentBlock = {
                hash: result.block_header ? result.block_header.hash : "",
                height: result.block_header ? result.block_header.height : 0,
                timestamp: result.block_header ? result.block_header.timestamp : 0,
                prevHash: result.block_header ? result.block_header.prev_hash : "",
                nonce: result.block_header ? result.block_header.nonce : 0,
                difficulty: result.block_header ? result.block_header.difficulty : 0,
                reward: result.block_header ? result.block_header.reward : 0,
                blockSize: result.block_header ? result.block_header.block_size : 0,
                blockWeight: result.block_header ? result.block_header.block_weight : 0,
                numTxs: result.block_header ? result.block_header.num_txes : 0,
                minerTx: result.miner_tx_hash || "",
            };

            // Get transaction hashes from the block JSON
            root.currentBlockTxs = [];
            if (blockJson && blockJson.tx_hashes) {
                for (var i = 0; i < blockJson.tx_hashes.length; i++) {
                    root.currentBlockTxs.push(blockJson.tx_hashes[i]);
                }
            }

            root.statusMessage = qsTr("Block found at height ") + root.currentBlock.height + translationManager.emptyString;
            root.errorState = false;
            root.searching = false;
        } catch (e) {
            root.statusMessage = qsTr("Error parsing block: ") + e + translationManager.emptyString;
            root.errorState = true;
            root.searching = false;
        }
    }

    function search(query) {
        if (!query || query.trim() === "") return;
        root.searchInput = query.trim();
        root.searchResult = {};

        if (root.searchType === "block") {
            searchBlock(query);
        } else {
            searchTransaction(query);
        }
    }

    function formatTimestamp(ts) {
        if (!ts || ts === 0) return "-";
        var date = new Date(ts * 1000);
        return date.toLocaleString();
    }

    function formatDifficulty(diff) {
        if (!diff || diff === 0) return "0";
        if (diff >= 1000000000000) return (diff / 1000000000000).toFixed(2) + " T";
        if (diff >= 1000000000) return (diff / 1000000000).toFixed(2) + " G";
        if (diff >= 1000000) return (diff / 1000000).toFixed(2) + " M";
        if (diff >= 1000) return (diff / 1000).toFixed(2) + " K";
        return diff.toString();
    }

    function formatHashrate(hr) {
        if (!hr || hr === 0) return "0 H/s";
        if (hr >= 1000000000) return (hr / 1000000000).toFixed(2) + " GH/s";
        if (hr >= 1000000) return (hr / 1000000).toFixed(2) + " MH/s";
        if (hr >= 1000) return (hr / 1000).toFixed(2) + " KH/s";
        return hr.toFixed(2) + " H/s";
    }

    function formatAtomic(amount) {
        if (!amount) return "0";
        // Nethxeum uses 8 decimals (COIN = 10^8), not Monero's 12
        return (amount / 100000000).toFixed(8);
    }

    function truncateHash(hash, len) {
        if (!hash) return "-";
        len = len || 8;
        if (hash.length <= len * 2 + 3) return hash;
        return hash.substring(0, len) + "..." + hash.substring(hash.length - len);
    }

    // Auto-refresh network stats every 10 seconds
    Timer {
        id: refreshTimer
        interval: 10000
        running: true
        repeat: true
        onTriggered: root.updateNetworkStats()
    }

    // Update network stats on page load
    Component.onCompleted: {
        root.updateNetworkStats();
    }

    ColumnLayout {
        id: mainLayout
        anchors.margins: 20
        anchors.topMargin: 0
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.right: parent.right
        spacing: 20

        // Header
        NethxeumComponents.LabelSubheader {
            Layout.topMargin: 30
            fontSize: 24
            textFormat: Text.RichText
            text: qsTr("Blockchain Explorer") + translationManager.emptyString
        }

        // Connection status
        Rectangle {
            id: connectionStatus
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            radius: 4
            color: root.errorState ? "#33FF0000" : root.isSynchronized ? "#332EB358" : "#33FF6C3C"
            visible: true
            border.color: root.errorState ? "#FF6C3C" : root.isSynchronized ? "#2EB358" : "#FF6C3C"
            border.width: 1

            RowLayout {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Rectangle {
                    width: 10
                    height: 10
                    radius: 5
                    color: root.errorState ? "#ff4444" : root.isSynchronized ? "#2EB358" : "#FF6C3C"
                    anchors.verticalCenter: parent.verticalCenter
                }

                NethxeumComponents.TextPlain {
                    text: root.errorState
                        ? qsTr("Disconnected - ") + root.statusMessage
                        : root.isSynchronized
                            ? qsTr("Synchronized - Daemon is connected")
                            : qsTr("Syncing... ") + root.bcHeight + "/" + root.bcTargetHeight
                    color: NethxeumComponents.Style.defaultFontColor
                    font.pixelSize: 13
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            NethxeumComponents.InlineButton {
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("⟳ Refresh")
                fontPixelSize: 12
                onClicked: root.updateNetworkStats()
            }
        }

        // Network stats grid
        NethxeumComponents.LabelSubheader {
            fontSize: 18
            textFormat: Text.RichText
            text: qsTr("Network Statistics") + translationManager.emptyString
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: statsGrid.height + 20
            color: NethxeumComponents.Style.blackTheme ? "#1A1A1A" : "#FAFAFA"
            radius: 6
            border.color: NethxeumComponents.Style.appWindowBorderColor
            border.width: 1

            GridLayout {
                id: statsGrid
                anchors.left: parent.left
                anchors.leftMargin: 20
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                columns: 4
                columnSpacing: 20
                rowSpacing: 14

                // Row 1
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Blockchain Height") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: root.bcHeight.toLocaleString()
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Network Hashrate") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: formatHashrate(root.hashrate)
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Difficulty") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: formatDifficulty(root.difficulty)
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Mempool Txs") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: root.txPoolSize.toLocaleString()
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                // Row 2
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Outgoing Peers") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: root.outgoingConnections.toLocaleString()
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Incoming Peers") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: root.incomingConnections.toLocaleString()
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Alt Blocks") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: root.altBlocksCount.toLocaleString()
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    NethxeumComponents.TextPlain {
                        text: qsTr("Daemon Version") + translationManager.emptyString
                        color: NethxeumComponents.Style.dimmedFontColor
                        font.pixelSize: 11
                    }
                    NethxeumComponents.TextPlain {
                        text: root.version || "-"
                        color: NethxeumComponents.Style.defaultFontColor
                        font.pixelSize: 18
                        font.bold: true
                    }
                }
            }
        }

        // Search section
        NethxeumComponents.LabelSubheader {
            Layout.topMargin: 10
            fontSize: 18
            textFormat: Text.RichText
            text: qsTr("Search Block / Transaction") + translationManager.emptyString
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: searchLayout.height + 24
            color: NethxeumComponents.Style.blackTheme ? "#1A1A1A" : "#FAFAFA"
            radius: 6
            border.color: NethxeumComponents.Style.appWindowBorderColor
            border.width: 1

            ColumnLayout {
                id: searchLayout
                anchors.left: parent.left
                anchors.leftMargin: 20
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                // Mode selector
                RowLayout {
                    spacing: 16

                    NethxeumComponents.RadioButton {
                        id: blockSearchMode
                        text: qsTr("Block (height or hash)") + translationManager.emptyString
                        fontSize: 15
                        checked: true
                        onClicked: {
                            checked = true;
                            txSearchMode.checked = false;
                            root.searchType = "block";
                        }
                    }

                    NethxeumComponents.RadioButton {
                        id: txSearchMode
                        text: qsTr("Transaction (hash)") + translationManager.emptyString
                        fontSize: 15
                        checked: false
                        onClicked: {
                            checked = true;
                            blockSearchMode.checked = false;
                            root.searchType = "transaction";
                        }
                    }
                }

                // Search input
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    NethxeumComponents.LineEdit {
                        id: searchInputField
                        Layout.fillWidth: true
                        fontSize: 15
                        placeholderFontSize: 14
                        placeholderText: root.searchType === "block"
                            ? qsTr("Enter block height (e.g. 500000) or block hash...") + translationManager.emptyString
                            : qsTr("Enter transaction hash (64 hex characters)...") + translationManager.emptyString
                        inputHeight: 36
                        onTextChanged: {
                            if (text.length > 0 && text.length % 10 === 0) {
                                // Auto-search when pasting long hashes
                            }
                        }
                        Keys.onReturnPressed: root.search(searchInputField.text)
                        Keys.onEnterPressed: root.search(searchInputField.text)
                        text: root.searchInput
                    }

                    NethxeumComponents.StandardButton {
                        id: searchButton
                        text: qsTr("Search") + translationManager.emptyString
                        enabled: searchInputField.text.trim().length > 0 && !root.searching
                        small: false
                        onClicked: root.search(searchInputField.text)
                    }

                    BusyIndicator {
                        width: 24
                        height: 24
                        running: root.searching
                        Layout.alignment: Qt.AlignVCenter
                    }

                    NethxeumComponents.StandardButton {
                        text: qsTr("Clear") + translationManager.emptyString
                        enabled: root.currentBlock.hash || root.currentTx.hash
                        small: true
                        primary: false
                        onClicked: {
                            root.currentBlock = ({});
                            root.currentBlockHeader = ({});
                            root.currentBlockTxs = [];
                            root.currentTx = ({});
                            root.statusMessage = "";
                            root.errorState = false;
                            searchInputField.text = "";
                            root.searchInput = "";
                        }
                    }
                }

                // Status message
                NethxeumComponents.TextPlain {
                    text: root.statusMessage
                    visible: root.statusMessage !== ""
                    color: root.errorState ? NethxeumComponents.Style.errorColor : NethxeumComponents.Style.green
                    font.pixelSize: 13
                }
            }
        }

        // Block details section (visible when a block is found)
        Rectangle {
            Layout.fillWidth: true
            visible: root.currentBlock.hash !== undefined && root.currentBlock.hash !== ""
            Layout.preferredHeight: blockDetailsColumn.height + 24
            color: NethxeumComponents.Style.blackTheme ? "#1A1A1A" : "#FAFAFA"
            radius: 6
            border.color: NethxeumComponents.Style.appWindowBorderColor
            border.width: 1

            ColumnLayout {
                id: blockDetailsColumn
                anchors.left: parent.left
                anchors.leftMargin: 20
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                NethxeumComponents.LabelSubheader {
                    fontSize: 17
                    textFormat: Text.RichText
                    text: qsTr("Block Details") + " #" + root.currentBlock.height + translationManager.emptyString
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 3
                    columnSpacing: 30
                    rowSpacing: 6

                    // Block hash
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Block Hash") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            NethxeumComponents.TextPlain {
                                text: root.currentBlock.hash
                                color: NethxeumComponents.Style.defaultFontColor
                                font.pixelSize: 13
                                font.family: NethxeumComponents.Style.fontMonoRegular.name
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            NethxeumComponents.InlineButton {
                                text: "📋"
                                fontPixelSize: 12
                                tooltip: qsTr("Copy hash") + translationManager.emptyString
                                onClicked: {
                                    clipboard.setText(root.currentBlock.hash);
                                    appWindow.showStatusMessage(qsTr("Copied to clipboard"), 3);
                                }
                            }
                        }
                    }

                    // Timestamp
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Timestamp") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: formatTimestamp(root.currentBlock.timestamp)
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Difficulty
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Difficulty") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: formatDifficulty(root.currentBlock.difficulty)
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Previous hash
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Previous Block") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            NethxeumComponents.TextPlain {
                                text: root.currentBlock.prevHash ? truncateHash(root.currentBlock.prevHash, 12) : "-"
                                color: NethxeumComponents.Style.defaultFontColor
                                font.pixelSize: 13
                                font.family: NethxeumComponents.Style.fontMonoRegular.name
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    hoverEnabled: true
                                    onClicked: {
                                        if (root.currentBlock.prevHash) {
                                            root.search(root.currentBlock.prevHash);
                                        }
                                    }
                                }
                            }
                            NethxeumComponents.InlineButton {
                                text: "🔍"
                                fontPixelSize: 12
                                tooltip: qsTr("Go to previous block") + translationManager.emptyString
                                onClicked: {
                                    if (root.currentBlock.prevHash) {
                                        root.search(root.currentBlock.prevHash);
                                    }
                                }
                            }
                        }
                    }

                    // Reward
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Reward") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: formatAtomic(root.currentBlock.reward) + " NTU"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Size / Weight
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Size / Weight") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: (root.currentBlock.blockSize / 1000).toFixed(1) + " KB / " + (root.currentBlock.blockWeight / 1000).toFixed(1) + " KB"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Nonce
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Nonce") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentBlock.nonce ? "0x" + root.currentBlock.nonce.toString(16) : "0"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }
                }

                // Separator
                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: NethxeumComponents.Style.appWindowBorderColor
                    Layout.topMargin: 8
                    Layout.bottomMargin: 4
                }

                // Transactions in this block
                NethxeumComponents.TextPlain {
                    text: qsTr("Transactions in this block") + " (" + root.currentBlock.numTxs + ")" + translationManager.emptyString
                    color: NethxeumComponents.Style.defaultFontColor
                    font.pixelSize: 15
                    font.bold: true
                }

                // Miner tx
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    color: "#1AFFFFFF"
                    radius: 3

                    RowLayout {
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter

                        NethxeumComponents.TextPlain {
                            text: "⛏ " + qsTr("Coinbase (miner) tx") + translationManager.emptyString
                            color: NethxeumComponents.Style.green
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Item { Layout.fillWidth: true }

                        NethxeumComponents.TextPlain {
                            text: truncateHash(root.currentBlock.minerTx, 10)
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 12
                            font.family: NethxeumComponents.Style.fontMonoRegular.name
                        }

                        NethxeumComponents.InlineButton {
                            text: "🔍"
                            fontPixelSize: 11
                            tooltip: qsTr("View transaction") + translationManager.emptyString
                            onClicked: {
                                root.searchType = "transaction";
                                blockSearchMode.checked = false;
                                txSearchMode.checked = true;
                                searchInputField.text = root.currentBlock.minerTx;
                                root.searchTransaction(root.currentBlock.minerTx);
                            }
                        }
                    }
                }

                // Regular transactions
                Repeater {
                    model: root.currentBlockTxs

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        color: index % 2 === 0 ? "transparent" : "#0DFFFFFF"
                        radius: 3

                        RowLayout {
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter

                            NethxeumComponents.TextPlain {
                                text: "Tx #" + (index + 1)
                                color: NethxeumComponents.Style.dimmedFontColor
                                font.pixelSize: 12
                            }

                            Item { Layout.fillWidth: true }

                            NethxeumComponents.TextPlain {
                                text: truncateHash(modelData, 12)
                                color: NethxeumComponents.Style.defaultFontColor
                                font.pixelSize: 12
                                font.family: NethxeumComponents.Style.fontMonoRegular.name
                            }

                            NethxeumComponents.InlineButton {
                                text: "🔍"
                                fontPixelSize: 11
                                tooltip: qsTr("View transaction") + translationManager.emptyString
                                onClicked: {
                                    root.searchType = "transaction";
                                    blockSearchMode.checked = false;
                                    txSearchMode.checked = true;
                                    searchInputField.text = modelData;
                                    root.searchTransaction(modelData);
                                }
                            }

                            NethxeumComponents.InlineButton {
                                text: "📋"
                                fontPixelSize: 11
                                tooltip: qsTr("Copy hash") + translationManager.emptyString
                                onClicked: {
                                    clipboard.setText(modelData);
                                    appWindow.showStatusMessage(qsTr("Copied to clipboard"), 3);
                                }
                            }
                        }
                    }
                }
            }
        }

        // Transaction details section (visible when a transaction is found)
        Rectangle {
            Layout.fillWidth: true
            visible: root.currentTx.hash !== undefined && root.currentTx.hash !== ""
            Layout.preferredHeight: txDetailsColumn.height + 24
            color: NethxeumComponents.Style.blackTheme ? "#1A1A1A" : "#FAFAFA"
            radius: 6
            border.color: NethxeumComponents.Style.appWindowBorderColor
            border.width: 1

            ColumnLayout {
                id: txDetailsColumn
                anchors.left: parent.left
                anchors.leftMargin: 20
                anchors.right: parent.right
                anchors.rightMargin: 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                NethxeumComponents.LabelSubheader {
                    fontSize: 17
                    textFormat: Text.RichText
                    text: qsTr("Transaction Details") + translationManager.emptyString
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 30
                    rowSpacing: 6

                    // Tx hash
                    ColumnLayout {
                        Layout.columnSpan: 2
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Transaction Hash") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            NethxeumComponents.TextPlain {
                                text: root.currentTx.hash
                                color: NethxeumComponents.Style.defaultFontColor
                                font.pixelSize: 13
                                font.family: NethxeumComponents.Style.fontMonoRegular.name
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            NethxeumComponents.InlineButton {
                                text: "📋"
                                fontPixelSize: 12
                                tooltip: qsTr("Copy hash") + translationManager.emptyString
                                onClicked: {
                                    clipboard.setText(root.currentTx.hash);
                                    appWindow.showStatusMessage(qsTr("Copied to clipboard"), 3);
                                }
                            }
                        }
                    }

                    // Block height
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Mined in Block") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentTx.blockHeight > 0 ? "#" + root.currentTx.blockHeight : qsTr("Pending (mempool)") + translationManager.emptyString
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.currentTx.blockHeight > 0) {
                                        root.searchType = "block";
                                        blockSearchMode.checked = true;
                                        txSearchMode.checked = false;
                                        searchInputField.text = root.currentTx.blockHeight.toString();
                                        root.searchBlock(root.currentTx.blockHeight.toString());
                                    }
                                }
                            }
                        }
                    }

                    // Fee
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Fee") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentTx.fee ? formatAtomic(root.currentTx.fee) + " NTU" : "-"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Unlock time
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Unlock Time") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentTx.unlockTime !== undefined
                                ? (root.currentTx.unlockTime > 0 ? root.currentTx.unlockTime.toLocaleString() : qsTr("None") + translationManager.emptyString)
                                : "-"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Input/Output counts
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Inputs / Outputs") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentTx.inputs !== undefined ? root.currentTx.inputs + " / " + root.currentTx.outputs : "-"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Ring size
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Ring Size") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentTx.ringSize !== undefined ? root.currentTx.ringSize.toLocaleString() : "-"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Version
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Tx Version") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: root.currentTx.version !== undefined ? root.currentTx.version.toString() : "-"
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }

                    // Block time
                    ColumnLayout {
                        spacing: 2
                        NethxeumComponents.TextPlain {
                            text: qsTr("Block Timestamp") + translationManager.emptyString
                            color: NethxeumComponents.Style.dimmedFontColor
                            font.pixelSize: 11
                        }
                        NethxeumComponents.TextPlain {
                            text: formatTimestamp(root.currentTx.blockTime || root.currentTx.blockTimestamp)
                            color: NethxeumComponents.Style.defaultFontColor
                            font.pixelSize: 13
                        }
                    }
                }

                // Tx hex (collapsible)
                Rectangle {
                    visible: root.currentTx.asHex && root.currentTx.asHex !== ""
                    Layout.fillWidth: true
                    height: 1
                    color: NethxeumComponents.Style.appWindowBorderColor
                    Layout.topMargin: 4
                }

                NethxeumComponents.CheckBox {
                    id: showHexCheckbox
                    visible: root.currentTx.asHex && root.currentTx.asHex !== ""
                    text: qsTr("Show raw transaction hex") + translationManager.emptyString
                    fontSize: 13
                }

                NethxeumComponents.TextPlain {
                    visible: showHexCheckbox.checked && root.currentTx.asHex
                    text: root.currentTx.asHex
                    color: NethxeumComponents.Style.defaultFontColor
                    font.pixelSize: 11
                    font.family: NethxeumComponents.Style.fontMonoRegular.name
                    wrapMode: Text.WrapAnywhere
                    Layout.fillWidth: true
                    Layout.maximumHeight: 120
                    clip: true
                }
            }
        }

        // Bottom spacer
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 20
        }
    }

    function onPageCompleted() {
        console.log("BlockExplorer page loaded");
        root.updateNetworkStats();
    }

    function clearFields() {
        root.currentBlock = ({});
        root.currentBlockHeader = ({});
        root.currentBlockTxs = [];
        root.currentTx = ({});
        root.statusMessage = "";
        root.errorState = false;
    }
}
