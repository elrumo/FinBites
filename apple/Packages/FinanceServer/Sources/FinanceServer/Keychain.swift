import Foundation
import Security

/// Generic passwords in the Keychain (DATA_AND_SYNC.md, "Security on the device"): server tokens under
/// `financeBites.server` (this device only), the custom AI key under `financeBites.ai` (synced).
public enum Keychain {
  public static let server = "financeBites.server"
  public static let ai = "financeBites.ai"

  public static func get(_ service: String, _ account: String) -> String? {
    var q = base(service, account)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: AnyObject?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
    return String(data: d, encoding: .utf8)
  }

  @discardableResult
  public static func set(_ value: String?, _ service: String, _ account: String) -> Bool {
    SecItemDelete(base(service, account) as CFDictionary)
    guard let value else { return true }
    var q = base(service, account)
    q[kSecValueData as String] = Data(value.utf8)
    q[kSecAttrAccessible as String] = service == server ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlock
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }

  private static func base(_ service: String, _ account: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
     kSecAttrSynchronizable as String: service == ai ? kCFBooleanTrue! : kCFBooleanFalse!,
     kSecUseDataProtectionKeychain as String: true]
  }
}
