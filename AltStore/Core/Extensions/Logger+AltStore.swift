//
//  Logger+AltStore.swift
//  AltStore
//
//  Created by Riley Testut on 10/2/23.
//  Copyright © 2023 Riley Testut. All rights reserved.
//

@_exported import OSLog

public extension Logger
{
    static let altstoreSubsystem = "com.rileytestut.AltStore" // Hardcoded because Bundle.main.bundleIdentifier is different for every user
    
    static let main = Logger(subsystem: altstoreSubsystem, category: "Main")
    static let sideload = Logger(subsystem: altstoreSubsystem, category: "Sideload")
    static let altjit = Logger(subsystem: altstoreSubsystem, category: "AltJIT")
}

public extension OSLogEntryLog.Level
{
    var localizedName: String {
        switch self
        {
        case .undefined: return NSLocalizedString("Undefined", value: "未定义", comment: "")
        case .debug: return NSLocalizedString("Debug", value: "调试", comment: "")
        case .info: return NSLocalizedString("Info", value: "信息", comment: "")
        case .notice: return NSLocalizedString("Notice", value: "提示", comment: "")
        case .error: return NSLocalizedString("Error", value: "错误", comment: "")
        case .fault: return NSLocalizedString("Fault", value: "故障", comment: "")
        @unknown default: return NSLocalizedString("Unknown", value: "未知", comment: "")
        }
    }
}
