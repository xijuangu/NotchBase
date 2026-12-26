import Foundation
#if canImport(NotchBaseSDK)
import NotchBaseSDK

public typealias ConfigurableModule = NotchBaseSDK.ConfigurableModule
public typealias ModuleSettingsStore<Value: Codable & Equatable> = NotchBaseSDK.ModuleSettingsStore<Value>
#endif
