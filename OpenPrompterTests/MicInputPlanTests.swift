//
//  MicInputPlanTests.swift
//  OpenPrompterTests
//
//  GitHub issue #12 — AirPods / Bluetooth mic never used for recording.
//  Verifies the pure mapping from the "preferred input" pin + the audio
//  session's available ports to the port the coordinator prefers and
//  whether it enables iOS 26 high-quality Bluetooth recording.
//

import XCTest
@testable import OpenPrompter

final class MicInputPlanTests: XCTestCase {

    private let builtIn = MicPort(uid: "Built-In Microphone", portType: AudioPortType.builtInMic, supportsHighQualityRecording: false)
    private let airPodsHQ = MicPort(uid: "AA:BB:CC:DD:EE:FF-tsco", portType: AudioPortType.bluetoothHFP, supportsHighQualityRecording: true)
    private let headsetHFP = MicPort(uid: "11:22:33:44:55:66-tsco", portType: AudioPortType.bluetoothHFP, supportsHighQualityRecording: false)
    private let usbMic = MicPort(uid: "AppleUSBAudioEngine:Rode:VideoMic", portType: AudioPortType.usbAudio, supportsHighQualityRecording: false)

    // MARK: auto

    func testAutoFollowsSystemRoute() {
        let plan = MicInputPlan.resolve(pin: "auto", ports: [builtIn, headsetHFP])
        XCTAssertNil(plan.preferredPortUID, "auto clears the preference so iOS routes to the headset")
        XCTAssertFalse(plan.usesHighQualityBluetooth)
    }

    func testAutoWithHighQualityAirPodsEnablesHighQuality() {
        let plan = MicInputPlan.resolve(pin: "auto", ports: [builtIn, airPodsHQ])
        XCTAssertNil(plan.preferredPortUID)
        XCTAssertTrue(plan.usesHighQualityBluetooth)
    }

    func testAutoWithOnlyBuiltIn() {
        let plan = MicInputPlan.resolve(pin: "auto", ports: [builtIn])
        XCTAssertEqual(plan, MicInputPlan(preferredPortUID: nil, usesHighQualityBluetooth: false))
    }

    // MARK: builtin (default)

    func testBuiltInPinPrefersBuiltInPortEvenWithAirPodsConnected() {
        let plan = MicInputPlan.resolve(pin: "builtin", ports: [builtIn, airPodsHQ])
        XCTAssertEqual(plan.preferredPortUID, builtIn.uid)
        XCTAssertFalse(plan.usesHighQualityBluetooth, "built-in keeps the video-recording mode")
    }

    func testNilPinIsTheBuiltInDefault() {
        let plan = MicInputPlan.resolve(pin: nil, ports: [airPodsHQ, builtIn])
        XCTAssertEqual(plan.preferredPortUID, builtIn.uid)
        XCTAssertFalse(plan.usesHighQualityBluetooth)
    }

    // MARK: pinned port

    func testPinnedAirPodsArePreferredWithHighQuality() {
        let plan = MicInputPlan.resolve(pin: airPodsHQ.uid, ports: [builtIn, airPodsHQ])
        XCTAssertEqual(plan.preferredPortUID, airPodsHQ.uid)
        XCTAssertTrue(plan.usesHighQualityBluetooth)
    }

    func testPinnedHFPHeadsetWithoutHighQualitySupport() {
        let plan = MicInputPlan.resolve(pin: headsetHFP.uid, ports: [builtIn, headsetHFP])
        XCTAssertEqual(plan.preferredPortUID, headsetHFP.uid)
        XCTAssertFalse(plan.usesHighQualityBluetooth)
    }

    func testPinnedUSBMicIsPreferredWithoutHighQuality() {
        let plan = MicInputPlan.resolve(pin: usbMic.uid, ports: [builtIn, airPodsHQ, usbMic])
        XCTAssertEqual(plan.preferredPortUID, usbMic.uid)
        XCTAssertFalse(plan.usesHighQualityBluetooth)
    }

    func testDisconnectedPinFallsBackToBuiltInNotToANearbyHeadset() {
        let plan = MicInputPlan.resolve(pin: usbMic.uid, ports: [builtIn, airPodsHQ])
        XCTAssertEqual(plan.preferredPortUID, builtIn.uid)
        XCTAssertFalse(plan.usesHighQualityBluetooth)
    }

    func testNoPortsYieldsNoPreference() {
        let plan = MicInputPlan.resolve(pin: "builtin", ports: [])
        XCTAssertEqual(plan, MicInputPlan(preferredPortUID: nil, usesHighQualityBluetooth: false))
    }

    // MARK: port classes

    func testBluetoothLEIsAMicButA2DPIsNot() {
        XCTAssertTrue(MicPort(uid: "le", portType: AudioPortType.bluetoothLE, supportsHighQualityRecording: false).isBluetoothMic)
        XCTAssertTrue(airPodsHQ.isBluetoothMic)
        XCTAssertFalse(MicPort(uid: "a2dp", portType: AudioPortType.bluetoothA2DP, supportsHighQualityRecording: true).isBluetoothMic)
        XCTAssertFalse(builtIn.isBluetoothMic)
    }

    // MARK: picker list

    @MainActor
    func testPickerListsBluetoothAndUSBButNotTheBuiltInDuplicate() {
        typealias D = AudioRouteMonitor.AudioInputDescriptor
        let inputs = [
            D(id: builtIn.uid, portName: "iPhone Microphone", portType: AudioPortType.builtInMic),
            D(id: airPodsHQ.uid, portName: "AirPods Pro", portType: AudioPortType.bluetoothHFP),
            D(id: usbMic.uid, portName: "VideoMic NTG", portType: AudioPortType.usbAudio),
        ]
        let listed = AudioRouteMonitor.selectableInputs(from: inputs)
        XCTAssertEqual(listed.map(\.id), [airPodsHQ.uid, usbMic.uid])
        XCTAssertEqual(listed.first?.displayName, "bluetooth — airpods pro")
    }

    /// An unplugged pinned mic is named, never shown as its raw port UID.
    func testDisconnectedPinLabelUsesTheSavedName() {
        XCTAssertEqual(AudioRouteMonitor.disconnectedPinLabel(name: "usb — rode ai-micro"),
                       "usb — rode ai-micro — not connected")
        XCTAssertEqual(AudioRouteMonitor.disconnectedPinLabel(name: "  "), "pinned mic — not connected")
    }
}
