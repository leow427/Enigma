import Contacts
import Foundation

struct MessagesContact: Sendable, Equatable {
  let name: String
  let phones: [String]
  let emails: [String]
  /// The phones labelled mobile or iPhone; a subset of `phones`.
  var mobilePhones: [String] = []
  var organization: String? = nil
  /// Contacts' label for each handle, such as mobile, home or work.
  var labels: [String: String] = [:]

  var handles: [String] { phones + emails }

  /// Handles in the order a new conversation prefers them: mobiles, other phones, then emails.
  var preferredHandles: [String] {
    var seen = Set<String>()
    return (mobilePhones + phones + emails).filter { seen.insert(MessagesHandle.key($0)).inserted }
  }

  /// Whether `query` could be asking for `name`: each of its words begins a different one of the
  /// name's, so "Ann" isn't Joanna and "S Smith" isn't Joanna Smith. Names in scripts written without spaces may match anywhere in a word.
  static func isNamed(_ name: String, by query: String) -> Bool {
    func words(_ text: String) -> [Substring] {
      text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)[...]
        .split { !($0.isLetter || $0.isNumber) }
    }
    // Longest first, so an initial takes what the fuller words leave.
    let asked = words(query).sorted { $0.count > $1.count }
    var has = words(name)
    // An emoji alone, as in "Mom ❤️".
    guard !asked.isEmpty else { return name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    return asked.allSatisfy { word in
      let isUnspaced = word.unicodeScalars.first.map {
        $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value)
          || (0x0E00...0x0E7F).contains($0.value)
      } ?? false
      if isUnspaced { return has.contains { $0.contains(word) } }
      guard let match = has.firstIndex(where: { $0.hasPrefix(word) }) else { return false }
      has.remove(at: match)
      return true
    }
  }

  /// What tells this card apart from another with the same name: company and labelled handles,
  /// led by the one a send would use, the handle of `latestChat` if there is one.
  func distinguishingDescription(latestChat: (handle: String, chatID: String)? = nil) -> String {
    let chatKey = latestChat.map { MessagesHandle.key($0.handle) }
    let handles = preferredHandles
    let listed = (handles.filter { MessagesHandle.key($0) == chatKey } + handles.filter { MessagesHandle.key($0) != chatKey })
      .map { handle in
        let text = labels[handle].map { "\($0) \(handle)" } ?? handle
        guard MessagesHandle.key(handle) == chatKey, let latestChat else { return text }
        return text + " (chat_id \(latestChat.chatID))"
      }
    let company = organization.flatMap { $0.isEmpty || $0 == name ? nil : " (\($0))" } ?? ""
    return "\(name)\(company): \(listed.joined(separator: ", "))"
  }

  /// Cards with the same name and exactly the same handles are one person saved twice, so
  /// they count once. Their mobile labels and other labels are combined, so which card
  /// Contacts lists first doesn't change the number chosen.
  static func mergingDuplicates(_ contacts: [MessagesContact]) -> [MessagesContact] {
    var merged: [MessagesContact] = []
    var indexes: [[String]: Int] = [:]
    for contact in contacts {
      let key = [contact.name.lowercased()] + Set(contact.handles.map { MessagesHandle.key($0) }).sorted()
      guard let index = indexes[key] else { indexes[key] = merged.count; merged.append(contact); continue }
      let kept = merged[index]
      func own(_ handle: String) -> String {
        kept.handles.first { MessagesHandle.key($0) == MessagesHandle.key(handle) } ?? handle
      }
      let mobileKeys = Set(kept.mobilePhones.map { MessagesHandle.key($0) })
      merged[index].mobilePhones += contact.mobilePhones.filter { !mobileKeys.contains(MessagesHandle.key($0)) }.map(own)
      for (handle, label) in contact.labels where merged[index].labels[own(handle)] == nil {
        merged[index].labels[own(handle)] = label
      }
      if kept.organization?.isEmpty ?? true { merged[index].organization = contact.organization }
    }
    return merged
  }
}

enum MessagesContactsAccess: String, Sendable, Equatable {
  case granted, denied
  /// Allowed, but Contacts couldn't be read, so "nobody found" means nothing.
  case unavailable
}

protocol MessagesContactDirectory: Sendable {
  /// Requests access the first time; afterwards reports the saved decision.
  func requestAccess() async -> MessagesContactsAccess
  func contacts() async throws -> [MessagesContact]
}

struct SystemContactDirectory: MessagesContactDirectory {
  func requestAccess() async -> MessagesContactsAccess {
    // Tests bring their own contacts, and must never prompt for the real ones.
    if TestHost.isActive { return .denied }
    switch CNContactStore.authorizationStatus(for: .contacts) {
    case .authorized, .limited: return .granted
    case .notDetermined:
      let granted = (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
      return granted ? .granted : .denied
    default: return .denied
    }
  }

  func contacts() async throws -> [MessagesContact] {
    try await Task.detached(priority: .userInitiated) {
      let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        CNContactOrganizationNameKey as CNKeyDescriptor, CNContactNicknameKey as CNKeyDescriptor,
        CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
      var contacts: [MessagesContact] = []
      var localizedLabels: [String: String] = [:]
      try CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
        let formatted = CNContactFormatter.string(from: contact, style: .fullName)
        let name = [formatted, contact.nickname, contact.organizationName]
          .compactMap { $0 }.first { !$0.isEmpty }
        let phones = contact.phoneNumbers.map(\.value.stringValue)
        let mobiles = contact.phoneNumbers.filter {
          $0.label == CNLabelPhoneNumberMobile || $0.label == CNLabelPhoneNumberiPhone
        }.map(\.value.stringValue)
        let emails = contact.emailAddresses.map { $0.value as String }
        guard let name, !(phones.isEmpty && emails.isEmpty) else { return }
        var labels: [String: String] = [:]
        let labelled = contact.phoneNumbers.map { ($0.value.stringValue, $0.label) }
          + contact.emailAddresses.map { ($0.value as String, $0.label) }
        for (handle, label) in labelled {
          guard let label, labels[handle] == nil else { continue }
          let text = localizedLabels[label] ?? CNLabeledValue<NSString>.localizedString(forLabel: label)
          localizedLabels[label] = text
          if !text.isEmpty { labels[handle] = text }
        }
        contacts.append(MessagesContact(name: name, phones: phones, emails: emails, mobilePhones: mobiles,
          organization: contact.organizationName, labels: labels))
      }
      return contacts
    }.value
  }
}

/// Messages stores phone handles in international form (+33612345678) while people save and type
/// them in many local ones (06 12 34 56 78). Both become the international form, read as numbers
/// of this Mac's region, so two handles are the same person only when the whole number is.
enum MessagesHandle {
  /// Equal for two ways of writing one handle. `home` is the calling code local numbers belong to.
  static func key(_ handle: String, home: String? = Self.home) -> String {
    let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
    // Emails, and senders with a name such as "Club2".
    if trimmed.contains("@") || trimmed.first?.isLetter == true { return trimmed.lowercased() }
    var digits = dialable(trimmed)
    guard digits.contains(where: \.isNumber) else { return trimmed.lowercased() }
    var isInternational = false
    for prefix in ["+", "00"] + (home == "1" ? ["011"] : []) where digits.hasPrefix(prefix) {
      let rest = digits.dropFirst(prefix.count)
      // Shorter than this, the zeros are part of a short code.
      guard prefix == "+" || rest.count >= 7 else { continue }
      digits = String(rest)
      isInternational = true
      break
    }
    guard digits.count >= 7 else { return digits }
    if !isInternational {
      // Without a region's code, or in a form it doesn't use, a number matches only itself.
      guard let home, let national = international(digits, home: home) else { return "local:" + digits }
      digits = national
    }
    // Mexico and Argentina had an extra digit for mobiles, which older handles still carry.
    if digits.count == 13, digits.hasPrefix("521") || digits.hasPrefix("549") { digits.remove(at: digits.index(digits.startIndex, offsetBy: 2)) }
    return "+" + digits
  }

  /// A local number with its country's code, or nil when it isn't a whole number there.
  private static func international(_ digits: String, home: String) -> String? {
    switch home {
    case "1":
      // Seven digits lack an area code, so they could be anyone's.
      return digits.count == 10 ? "1" + digits : digits.count == 11 && digits.hasPrefix("1") ? digits : nil
    case "7" where digits.count == 11 && (digits.hasPrefix("8") || digits.hasPrefix("7")):
      return "7" + digits.dropFirst()
    case "36" where digits.hasPrefix("06"):
      return home + digits.dropFirst(2)
    default:
      // Brazil's 55 is also an area code, whose mobiles have 11 digits without the country's code.
      if digits.count >= (home == "55" ? 12 : 11), digits.hasPrefix(home) { return digits }
      // The 0 dialled inside the country isn't part of the number, except in these.
      let keepsZero = ["39", "378", "225", "241", "242"].contains(home)
      return home + (digits.hasPrefix("0") && !keepsZero ? digits.dropFirst() : Substring(digits))
    }
  }

  /// What to dial: the digits with a leading +, without an extension ("x89", "ext. 89", "#89")
  /// or the "(0)" in +44 (0)7700 900123, which is dialled only inside the country.
  static func dialable(_ handle: String) -> String {
    var number = ""
    var rest = Substring(handle).unicodeScalars
    while let scalar = rest.popFirst() {
      switch scalar {
      case "0"..."9": number.unicodeScalars.append(scalar)
      case "+" where number.isEmpty: number = "+"
      case "(" where (number.hasPrefix("+") || number.hasPrefix("00")) && rest.starts(with: "0)".unicodeScalars):
        rest = rest.dropFirst(2)
      case "x", "X", "e", "E", "#", ",", ";":
        if number.count > 1 { return number }
      default:
        // Digits of other scripts, such as Arabic ones.
        if scalar.properties.numericType == .decimal, let digit = Character(scalar).wholeNumberValue { number += String(digit) }
      }
    }
    return number
  }

  /// The handle a new conversation is started with.
  static func address(_ handle: String) -> String {
    handle.contains("@") ? handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : dialable(handle)
  }

  /// This Mac's region's calling code. Tests always read numbers as American ones.
  static let home: String? = TestHost.isActive ? "1" : Locale.current.region.flatMap { callingCode(region: $0.identifier) }

  static func callingCode(region: String) -> String? {
    regions.first { $0.value.split(separator: " ").contains(Substring(region)) }?.key
  }

  /// Regions by calling code, as macOS lists them. In a region that isn't here, local numbers
  /// match only the same local form.
  private static let regions = [
    "1": "AG AI BB BS CA DM DO GD GU JM KN KY LC MS PR TC TT US VC VG", "7": "KZ RU", "20": "EG", "27": "ZA",
    "30": "GR", "31": "NL", "32": "BE", "33": "FR", "34": "ES", "36": "HU", "39": "IT", "40": "RO", "41": "CH",
    "43": "AT", "44": "GB", "45": "DK", "46": "SE", "47": "NO", "48": "PL", "49": "DE", "51": "PE", "52": "MX",
    "54": "AR", "55": "BR", "56": "CL", "57": "CO", "58": "VE", "60": "MY", "61": "AU", "62": "ID", "63": "PH",
    "64": "NZ", "65": "SG", "66": "TH", "81": "JP", "82": "KR", "84": "VN", "86": "CN", "90": "TR", "91": "IN",
    "92": "PK", "94": "LK", "212": "MA", "213": "DZ", "216": "TN", "220": "GM", "221": "SN", "223": "ML", "224": "GN",
    "225": "CI", "227": "NE", "230": "MU", "232": "SL", "233": "GH", "234": "NG", "235": "TD", "236": "CF",
    "237": "CM", "239": "ST", "242": "CG", "244": "AO", "245": "GW", "248": "SC", "254": "KE", "255": "TZ",
    "256": "UG", "261": "MG", "262": "RE", "263": "ZW", "264": "NA", "267": "BW", "268": "SZ", "351": "PT",
    "352": "LU", "353": "IE", "354": "IS", "355": "AL", "356": "MT", "357": "CY", "358": "FI", "359": "BG",
    "370": "LT", "371": "LV", "372": "EE", "373": "MD", "374": "AM", "380": "UA", "382": "ME", "385": "HR",
    "386": "SI", "389": "MK", "420": "CZ", "421": "SK", "423": "LI", "502": "GT", "503": "SV", "504": "HN",
    "505": "NI", "506": "CR", "507": "PA", "591": "BO", "592": "GY", "593": "EC", "595": "PY", "596": "MQ",
    "597": "SR", "598": "UY", "679": "FJ", "680": "PW", "852": "HK", "853": "MO", "856": "LA", "886": "TW",
    "961": "LB", "962": "JO", "965": "KW", "966": "SA", "967": "YE", "968": "OM", "971": "AE", "972": "IL",
    "973": "BH", "974": "QA",
  ]

  static func isAddress(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains("@") { return trimmed.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil }
    let allowed = CharacterSet(charactersIn: "+0123456789 ()-.")
    return trimmed.unicodeScalars.allSatisfy(allowed.contains) && trimmed.filter(\.isNumber).count >= 3
  }
}

/// Resolves handles to names once per request. Without Contacts access, names are omitted.
actor MessagesNameBook {
  private let directory: any MessagesContactDirectory
  private var loaded: (access: MessagesContactsAccess, contacts: [MessagesContact], names: [String: String])?

  init(directory: any MessagesContactDirectory) { self.directory = directory }

  var access: MessagesContactsAccess { get async { await load().access } }

  func contacts() async -> [MessagesContact] { await load().contacts }

  func name(for handle: String?) async -> String? {
    guard let handle else { return nil }
    return await load().names[MessagesHandle.key(handle)]
  }

  private func load() async -> (access: MessagesContactsAccess, contacts: [MessagesContact], names: [String: String]) {
    if let loaded { return loaded }
    var access = await directory.requestAccess()
    var contacts: [MessagesContact] = []
    if access == .granted {
      do { contacts = try await directory.contacts() } catch { access = .unavailable }
    }
    var names: [String: String] = [:]
    for contact in contacts {
      for handle in contact.handles where names[MessagesHandle.key(handle)] == nil {
        names[MessagesHandle.key(handle)] = contact.name
      }
    }
    let result = (access, contacts, names)
    loaded = result
    return result
  }
}
