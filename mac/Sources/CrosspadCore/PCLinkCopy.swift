/// Spanish lines a person can act on. The next step shows them; this layer only produces them.
public enum PCLinkCopy {
    public static let looking = "Buscando el PC en la red."
    public static let pairing = "Emparejando con el PC. Compara el código en las dos pantallas."
    public static let connecting = "Conectando con el PC."
    public static let connected = "Conectado con el PC."
    public static let stopped = "El enlace con el PC está apagado."
    public static let lost = "Se perdió el enlace con el PC. Se reintentará solo."

    public static let cannotConnect =
        "No se pudo conectar con el PC. Comprueba que Crosspad esté abierto en el PC y que los dos estén en la misma red."
    public static let noPC = "En la laptop, abre Crosspad y elige Emparejar una Mac"
    public static let certificateChanged =
        "El certificado del PC no coincide con el emparejado. Olvida este PC y vuelve a emparejarlo."
    public static let pairingMismatch =
        "El código no coincide. Cancela y vuelve a emparejar desde Emparejar una Mac en el PC."
    public static let pairingCancelled = "Se canceló el emparejamiento. No se guardó nada."
    public static let pairingTimeout =
        "El emparejamiento tardó demasiado. Vuelve a elegir Emparejar una Mac en el PC e inténtalo otra vez."
    public static let pairingFailed =
        "El PC rechazó el emparejamiento. Vuelve a intentarlo desde Emparejar una Mac en el PC."
    public static let wrongToken =
        "El PC no aceptó este Mac. Olvida este PC y vuelve a emparejarlo."
    public static let badFrame =
        "El PC envió un mensaje que no se puede leer. Se cerró la conexión."
    public static let storeFailed =
        "No se pudo guardar el PC emparejado. Vuelve a emparejarlo."
}
