enum AppKind { apk, aab, ipa }

enum Severity { error, warning, info }

/// The store requirements shown as a checklist.
enum StoreCheck {
  targetSdk('Target API level'),
  sixtyFourBit('64-bit native code'),
  pageSize('16 KB page size'),
  releaseBuild('Release build'),
  certificate('Signing certificate'),
  profile('Provisioning profile');

  const StoreCheck(this.label);

  final String label;
}

class Finding {
  const Finding(this.severity, this.title, this.detail, {this.link, this.check});

  final StoreCheck? check;

  final Severity severity;
  final String title;
  final String detail;

  /// Where the rule is documented.
  final String? link;
}

enum SizeCategory {
  dartCode('Dart code'),
  engine('Flutter engine'),
  nativeLibs('Other native'),
  dex('DEX (Java/Kotlin)'),
  assets('Flutter assets'),
  resources('Resources'),
  frameworks('Frameworks'),
  other('Other');

  const SizeCategory(this.label);

  final String label;
}

class SizedItem {
  const SizedItem(this.name, {required this.compressed, required this.size, this.category});

  final String name;

  /// Bytes it takes in the file.
  final int compressed;

  /// Bytes once unpacked.
  final int size;
  final SizeCategory? category;
}

class AppPermission {
  const AppPermission(this.name, {this.note, this.restricted = false, this.sensitive = false});

  final String name;
  final String? note;

  /// Google Play asks for a declaration before allowing it.
  final bool restricted;
  final bool sensitive;
}

class AppComponent {
  const AppComponent({required this.type, required this.name, this.permission});

  final String type;
  final String name;
  final String? permission;
}

class CertificateInfo {
  const CertificateInfo({
    required this.subject,
    required this.issuer,
    required this.sha256,
    this.notBefore,
    this.notAfter,
    this.scheme = '',
  });

  final String subject;
  final String issuer;
  final String sha256;
  final DateTime? notBefore;
  final DateTime? notAfter;

  /// Where it was read from, such as `APK Signature Scheme v2`.
  final String scheme;

  bool get isDebug => subject.contains('CN=Android Debug');
}

enum ProfileType {
  development('Development'),
  adHoc('Ad Hoc'),
  appStore('App Store'),
  enterprise('Enterprise');

  const ProfileType(this.label);

  final String label;
}

class ProvisioningProfile {
  const ProvisioningProfile({
    required this.name,
    required this.type,
    this.teamName = '',
    this.teamId = '',
    this.expires,
    this.deviceCount = 0,
    this.entitlements = const {},
  });

  final String name;
  final ProfileType type;
  final String teamName;
  final String teamId;
  final DateTime? expires;
  final int deviceCount;
  final Map<String, String> entitlements;
}

class NativeLibrary {
  const NativeLibrary({
    required this.abi,
    required this.name,
    required this.size,
    required this.compressed,
    this.stored = false,
    this.loadAlignment,
    this.relroAligned,
    this.zipAligned,
  });

  final String abi;
  final String name;
  final int size;
  final int compressed;

  /// Not compressed in the file, so the device maps it straight from there.
  final bool stored;

  /// Smallest alignment of its LOAD segments; null when unreadable.
  final int? loadAlignment;
  final bool? relroAligned;

  /// Whether a stored library starts on a 16 KB boundary; null when compressed.
  final bool? zipAligned;
}

class DexFile {
  const DexFile({
    required this.name,
    required this.size,
    this.methodRefs = 0,
    this.fieldRefs = 0,
    this.classes = 0,
  });

  final String name;
  final int size;
  final int methodRefs;
  final int fieldRefs;
  final int classes;
}

class AppReport {
  AppReport({
    required this.path,
    required this.kind,
    required this.fileSize,
    required this.modified,
  });

  final String path;
  final AppKind kind;
  final int fileSize;
  final DateTime modified;

  String? appId;
  String? appName;
  String? versionName;
  String? versionCode;
  int? minSdk;
  int? targetSdk;
  int? compileSdk;
  String? minOsVersion;
  String? builtWithSdk;

  /// Set when the manifest or Info.plist could not be read.
  bool manifestRead = false;
  bool flutterDebug = false;

  // Sizes.
  Map<SizeCategory, SizedItem> categories = {};
  List<SizedItem> largest = [];
  List<SizedItem> assetFolders = [];
  List<SizedItem> assets = [];
  List<SizedItem> fonts = [];
  List<SizedItem> frameworks = [];

  /// Bytes in the file that never reach a device (debug symbols, signatures).
  int undeliveredBytes = 0;

  /// Estimated download per CPU type; a single entry keyed `''` without one.
  Map<String, int> downloadByAbi = {};

  // Permissions and security.
  List<AppPermission> permissions = [];
  bool debuggable = false;
  bool testOnly = false;
  bool? cleartextTraffic;
  bool? allowBackup;
  bool networkSecurityConfig = false;
  List<AppComponent> exported = [];
  Map<String, String> usageDescriptions = {};
  bool atsArbitraryLoads = false;
  List<String> atsExceptions = [];
  List<String> backgroundModes = [];
  bool? privacyManifest;

  // Signing.
  CertificateInfo? certificate;
  ProvisioningProfile? profile;
  bool signed = false;

  // Native content.
  List<NativeLibrary> nativeLibs = [];
  List<DexFile> dex = [];

  /// Zip alignment an app bundle asks Play to use, in bytes.
  int? bundlePageAlignment;

  List<Finding> findings = [];

  /// Parts that could not be analyzed.
  List<String> notes = [];

  Set<String> get abis => {for (final lib in nativeLibs) lib.abi};

  int get methodRefs => dex.fold(0, (sum, file) => sum + file.methodRefs);
}
