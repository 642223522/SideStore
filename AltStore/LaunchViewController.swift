//
//  LaunchViewController.swift
//  AltStore
//
//  Created by Riley Testut on 7/30/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit

import SideSign
import UniformTypeIdentifiers
import CryptoKit
import SwiftUI

final class LaunchViewController: UIViewController {
    private var didFinishLaunching = false
    private var retries = 0
    private var maxRetries = 3
    private var splashViewModel = SplashViewModel()
    private var destinationViewController: TabBarController?
    private var startTime: Date!

    override func viewDidLoad() {
        super.viewDidLoad()
        debugLog("[LaunchViewController] viewDidLoad()")
        destinationViewController = storyboard!.instantiateViewController(withIdentifier: "tabBarController") as? TabBarController

        #if !os(tvOS)
            if !UserDefaults.standard.hasCompletedOnboarding {
                let hostingController = UIHostingController(rootView: OnboardingView { [weak self] in
                    Task { @MainActor in
                        self?.transitionToMainInterface()
                    }
                })
                embed(child: hostingController)
                return
            }
        #endif

        let splashHosting = UIHostingController(rootView: SplashView(viewModel: splashViewModel))
        embed(child: splashHosting)
    }

    @MainActor
    private func embed(child: UIViewController) {
        child.loadViewIfNeeded()
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(child.view)
        child.didMove(toParent: self)

        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: view.topAnchor),
            child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        debugLog("LaunchViewController.viewDidAppear() invoked")
        super.viewDidAppear(animated)
        guard !didFinishLaunching else { return }
        startTime = Date()
        splashViewModel.updateStatus(NSLocalizedString("Starting…", value: "正在启动…", comment: ""))
        
        // spin off the startup sequence concurrently
        Task.detached { [weak self] in
            await self?.runLaunchSequence()
        }
        Task.detached { [weak self] in
            await self?.doPostLaunch()
        }
    }

    private nonisolated func runLaunchSequence() async {
        guard await retries < maxRetries else { return }
        await MainActor.run{
            retries += 1
        }
        do {
            try await DatabaseManager.shared.start()
            await self.finishLaunching()
        } catch {
            await self.handleLaunchError(error, retryCallback: self.runLaunchSequence)
        }
    }

    private nonisolated func doPostLaunch() async {
        #if !targetEnvironment(simulator)
        await detectAndImportAccountFile()
        #endif
    }

    @MainActor
    func displayError(_ msg: String) {
        debugLog("[SideStore] \(msg)")
        let alert = UIAlertController(title: "Error launching SideStore", message: msg, preferredStyle: .alert)
        self.present(alert, animated: true)
    }
    
    func detectAndImportAccountFile() {
        let accountFileURL = FileManager.default.documentsDirectory.appendingPathComponent(AppConstants.accountConfigurationFileName)
        guard FileManager.default.fileExists(atPath: accountFileURL.path) else { return }
        guard let data = try? Data(contentsOf: accountFileURL) else { return }
        
        let checksum = SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
        guard checksum != UserDefaults.standard.acctFileChecksum else {
            debugLog("[LaunchViewController] Skipping import for \(accountFileURL.lastPathComponent): checksum unchanged.")
            return
        }

        let alert = ImportAccountAlertController.make(data: data, checksum: checksum, presentingViewController: self)
        self.present(alert, animated: true)
    }

    @MainActor
    func handleLaunchError(_ error: Error, retryCallback: (() async -> Void)? = nil) {
        let (title, message, extraActions) = self.parseLaunchErrorDetails(error, retryCallback: retryCallback)

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        extraActions.forEach { alert.addAction($0) }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Retry", value: "重试", comment: ""), style: .default) { _ in
            Task { await retryCallback?() }
        })
        present(alert, animated: true)
    }

    @MainActor
    private func parseLaunchErrorDetails(_ error: Error, retryCallback: (() async -> Void)?) -> (title: String, message: String, extraActions: [UIAlertAction]) {
        if let dbError = error as? DatabaseError {
            switch dbError {
            case .databaseDowngradeDetected(let reason):
                let resetAction = UIAlertAction(title: NSLocalizedString("Reset Database", value: "重置数据库", comment: ""), style: .destructive) { [weak self] _ in
                    DatabaseManager.recreateDatabase()
                    Task {
                        await MainActor.run { self?.retries = 0 }
                        await retryCallback?()
                    }
                }
                return (
                    title: dbError.errorDescription ?? NSLocalizedString("Database Downgrade Detected", value: "检测到数据库降级", comment: ""),
                    message: reason,
                    extraActions: [resetAction]
                )
            case .missingAppGroup(let reason), .migrationFailed(let reason):
                return (
                    title: dbError.errorDescription ?? NSLocalizedString("Database Error", value: "数据库错误", comment: ""),
                    message: reason,
                    extraActions: []
                )
            }
        }

        let nsError = error as NSError
        let title = nsError.userInfo[NSLocalizedFailureErrorKey] as? String ?? NSLocalizedString("Unable to Launch SideStore", value: "无法启动 SideStore", comment: "")
        let desc = ([nsError.debugDescription] + nsError.underlyingErrors.map { ($0 as NSError).debugDescription }).joined(separator: "\n\n")
        return (title: title, message: desc, extraActions: [])
    }

    @MainActor
    func finishLaunching() async {
        guard !didFinishLaunching else { return }

        #if !os(tvOS)
            if !UserDefaults.standard.hasCompletedOnboarding {
                await AppManager.shared.reconcileInstalledApps()
                // zh-hans mod: sources removed — no source update on launch.
                didFinishLaunching = true
                return
            }
        #endif

        didFinishLaunching = true
        
        splashViewModel.updateStatus(NSLocalizedString("Loading apps…", value: "正在加载应用…", comment: ""))
        await AppManager.shared.reconcileInstalledApps()
        // zh-hans mod: sources removed — skip the launch-time source update
        // (and its "Some sources were unable to load" toast) entirely.
        splashViewModel.updateStatus(NSLocalizedString("Almost there…", value: "马上就好…", comment: ""))

        let elapsed = abs(startTime.timeIntervalSinceNow)
        let remaining = elapsed >= 1 ? 0 : 1 - elapsed
        try? await Task.sleep(nanoseconds: UInt64(remaining * 500_000_000))

        transitionToMainInterface()
    }

    @MainActor
    private func transitionToMainInterface() {
        let destinationVC = destinationViewController!

        embed(child: destinationVC)

        // Set initial alpha for fade-in
        destinationVC.view.alpha = 0

        UIView.transition(with: view, duration: 0.3, options: .transitionCrossDissolve) { [self] in
            for child in self.children where child !== destinationVC {
                child.view.alpha = 0
            }

            destinationVC.view.alpha = 1
        } completion: { [self] _ in
            debugLog("[LaunchViewController] Transition complete - exiting LaunchViewController, handing off to TabBarController")
            for child in self.children where child !== destinationVC {
                child.willMove(toParent: nil)
                child.view.removeFromSuperview()
                child.removeFromParent()
            }
            self.destinationViewController = destinationVC
            
            Task.detached { @MainActor [weak self] in
                guard let self = self else { return }
                if AppBootManager.shared.needsPairingPrompt {
                    await AppBootManager.shared.promptForPairing(on: self)
                }
                
                if AppBootManager.shared.needsSideJITPrompt {
                    SideJITManager.shared.presentJITPrompt(presentingVC: self)
                }
            }
        }
    }

    // zh-hans mod: the launch-time known/blocked-sources check was removed
    // together with the rest of the sources feature.
}
