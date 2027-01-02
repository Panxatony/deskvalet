import ButlerKit
import Foundation

public enum WriteStep: Sendable {
    case openFolder, checkVolume, create, write, sync, close, reopen, read, delete

    var text: String {
        switch self {
        case .openFolder: tr("Ordner öffnen", "open folder")
        case .checkVolume: tr("Volume prüfen", "check volume")
        case .create: tr("Anlegen", "create")
        case .write: tr("Schreiben", "write")
        case .sync: tr("Sichern", "sync")
        case .close: tr("Schließen", "close")
        case .reopen: tr("Wieder öffnen", "reopen")
        case .read: tr("Lesen", "read")
        case .delete: tr("Löschen", "delete")
        }
    }
}

public enum SMBError: JobFailure, Equatable, LocalizedError {
    case invalidAddress
    case passwordInAddress
    case missingUsername
    case missingPassword
    case mountFailed(Int32)
    case notMounted
    case serverNotFound
    case listFailed(Int32)
    case rejectedWithoutPassword
    case notSMB(String)
    case writeTest(step: WriteStep, code: Int32)
    case contentMismatch

    /// Falsche Zugangsdaten nicht ständig wiederholen, sonst sperrt der Server das Konto.
    public var needsUserAction: Bool {
        switch self {
        case .invalidAddress, .passwordInAddress, .missingUsername, .missingPassword: true
        case .mountFailed(let c): [EAUTH, EACCES, EPERM, -5045, -5046, -5997, -5999].contains(c)
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: tr("Ungültige Adresse. Erwartet wird z. B. smb://nas.local/Daten", "Invalid address. Expected something like smb://nas.local/Data")
        case .passwordInAddress: tr("Bitte kein Passwort in die Adresse schreiben.", "Please do not put a password in the address.")
        case .missingUsername: tr("Der Benutzername fehlt.", "The user name is missing.")
        case .missingPassword: tr("Kein Passwort im Schlüsselbund. Bitte in den Einstellungen eintragen.", "No password in the keychain. Please enter it in the settings.")
        case .mountFailed(let c): tr("Verbinden fehlgeschlagen: \(Self.mountText(c))", "Connection failed: \(Self.mountText(c))")
        // Macs lehnen die Anmeldung von smbutil (NTLM) meist auch mit richtigem Passwort ab, das Verbinden klappt trotzdem.
        case .listFailed(EX_NOPERM): tr("Freigaben nicht abrufbar: Benutzername oder Passwort falsch, oder Konto gesperrt. Ist der Server ein Mac, kann das auch bei richtigem Passwort passieren. Trage dann den Freigabenamen mit ein, z. B. smb://mac.local/Daten",
                                        "Could not list shares: wrong user name or password, or account locked. If the server is a Mac, this can happen even with the correct password. In that case, include the share name, e.g. smb://mac.local/Data")
        case .listFailed(let c): tr("Freigaben nicht abrufbar. Ist der Server erreichbar? (\(c))", "Could not list shares. Is the server reachable? (\(c))")
        case .rejectedWithoutPassword: tr("Freigaben nicht abrufbar: Der Server hat die Anmeldung abgelehnt, ohne das Passwort zu prüfen.", "Could not list shares: the server refused the login without checking the password.")
        case .serverNotFound: tr("Der Server antwortet nicht. Ist er noch eingeschaltet?", "The server is not responding. Is it still turned on?")
        case .notMounted: tr("Das Share ist nicht gemountet.", "The share is not mounted.")
        case .notSMB(let p): tr("\(p) ist kein SMB-Volume. Es wurde nichts geschrieben.", "\(p) is not an SMB volume. Nothing was written.")
        case .writeTest(let step, let c): tr("Schreibtest fehlgeschlagen (\(step.text)): \(String(cString: strerror(c)))", "Write test failed (\(step.text)): \(String(cString: strerror(c)))")
        case .contentMismatch: tr("Schreibtest fehlgeschlagen: Gelesene Daten weichen ab.", "Write test failed: the data read back differs.")
        }
    }

    private static func mountText(_ c: Int32) -> String {
        switch c {
        case EAUTH, -5999: tr("Benutzername oder Passwort falsch, oder Konto gesperrt (\(c))", "wrong user name or password, or account locked (\(c))")
        case ENOENT, -5998: tr("Freigabe nicht gefunden (\(c))", "share not found (\(c))")
        case -5045, -5046: tr("Das Passwort muss auf dem Server geändert werden (\(c))", "the password must be changed on the server (\(c))")
        case EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ETIMEDOUT, ECONNREFUSED:
            tr("Server nicht erreichbar (\(c))", "server not reachable (\(c))")
        case 1...: "\(String(cString: strerror(c))) (\(c))"
        default: tr("Fehler \(c)", "error \(c)")
        }
    }
}
