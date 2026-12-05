import Foundation
import GameController
import Combine

@MainActor
final class GameControllerManager: ObservableObject {
    @Published var connectedController: GCController?
    @Published var isSearching: Bool = false

    var onInput: (@MainActor (GCExtendedGamepad) -> Void)?

    private let inputHandler: ControllerInputHandler
    private let appState: AppState
    private var displayLink: CVDisplayLink?
    private var isRunning = false
    private var supportedControllers: [GCController] = []

    init(inputHandler: ControllerInputHandler, appState: AppState) {
        self.inputHandler = inputHandler
        self.appState = appState
        setupNotifications()
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let controller = notification.object as? GCController else { return }
            Task { @MainActor [weak self] in
                self?.handleControllerConnected(controller)
            }
        }

        NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let controller = notification.object as? GCController else { return }
            Task { @MainActor [weak self] in
                self?.handleControllerDisconnected(controller)
            }
        }
    }

    func startDiscovery() {
        GCController.startWirelessControllerDiscovery { [weak self] in
            Task { @MainActor [weak self] in
                self?.isSearching = false
            }
        }
        isSearching = true

        for controller in GCController.controllers() {
            handleControllerConnected(controller)
        }
    }

    func stopDiscovery() {
        GCController.stopWirelessControllerDiscovery()
        stopInputPolling()
    }

    func handleControllerConnected(_ controller: GCController) {
        guard controller.extendedGamepad != nil,
              !supportedControllers.contains(where: { $0 === controller }) else { return }
        supportedControllers.append(controller)

        if connectedController == nil {
            selectController(controller)
        }
    }

    func handleControllerDisconnected(_ controller: GCController) {
        supportedControllers.removeAll { $0 === controller }
        guard connectedController === controller else { return }
        selectController(supportedControllers.first)
    }

    private func selectController(_ controller: GCController?) {
        if controller == nil {
            stopInputPolling()
        } else {
            inputHandler.resetInputState()
        }
        connectedController = controller
        appState.isControllerConnected = controller != nil
        appState.controllerName = controller?.vendorName

        if controller != nil {
            startInputPolling()
        }
    }

    private func startInputPolling() {
        guard !isRunning else { return }
        isRunning = true

        CVDisplayLinkCreateWithActiveCGDisplays(&displayLink)
        guard let displayLink = displayLink else { return }

        let opaquePointer = Unmanaged.passUnretained(self).toOpaque()

        CVDisplayLinkSetOutputCallback(
            displayLink,
            { (displayLink: CVDisplayLink,
               inNow: UnsafePointer<CVTimeStamp>,
               inOutputTime: UnsafePointer<CVTimeStamp>,
               flagsIn: CVOptionFlags,
               flagsOut: UnsafeMutablePointer<CVOptionFlags>,
               displayLinkContext: UnsafeMutableRawPointer?) -> CVReturn in
                guard let context = displayLinkContext else { return kCVReturnError }
                let manager = Unmanaged<GameControllerManager>.fromOpaque(context).takeUnretainedValue()
                Task { @MainActor in
                    manager.pollControllerInput()
                }
                return kCVReturnSuccess
            },
            opaquePointer
        )

        CVDisplayLinkStart(displayLink)
    }

    private func stopInputPolling() {
        inputHandler.resetInputState()
        guard isRunning else { return }
        isRunning = false

        if let displayLink = displayLink {
            CVDisplayLinkStop(displayLink)
        }
        displayLink = nil
    }

    private func pollControllerInput() {
        guard isRunning, let controller = connectedController,
              let gamepad = controller.extendedGamepad else { return }

        onInput?(gamepad)
    }
}