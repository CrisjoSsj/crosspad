/// Spanish lines about the laptop, shown in the pairing window and the menu.
public enum PCLinkCopy {
    public static let lost = "Se perdió el enlace con la laptop. Se reintentará solo."

    public static let noPC = "En la laptop, abre Crosspad y elige Emparejar una Mac"
    public static let certificateChanged =
        "Esta laptop ya no es la que emparejaste. Elige Olvidar y vuelve a emparejarla."
    public static let pairingMismatch =
        "El código no coincide, así que no se guardó nada. Vuelve a elegir Emparejar una Mac en la laptop."
    public static let pairingCancelled = "Se canceló el emparejamiento. No se guardó nada."
    public static let pairingTimeout =
        "El emparejamiento tardó demasiado. Vuelve a elegir Emparejar una Mac en la laptop."
    public static let pairingFailed =
        "La laptop rechazó el emparejamiento. Vuelve a elegir Emparejar una Mac en la laptop."
    public static let wrongToken =
        "La laptop ya no reconoce esta Mac. Elige Olvidar y vuelve a emparejarla."
    public static let badFrame =
        "La laptop envió algo que no se puede leer y se cerró la conexión. Actualiza Crosspad en los dos equipos."
    public static let keyUnreadable =
        "No se pudo leer la laptop guardada en el llavero. Desactiva y activa Crosspad y elige Permitir."
    public static let storeFailed =
        "No se pudo guardar la laptop en el llavero. Vuelve a emparejarla."
}
