//! What the person reads, in Spanish or English by the Windows display language.

use crosspad_core::frame::{Main, Refusal};
use crosspad_core::pc::{Phase, Status};
use windows::Win32::Globalization::GetUserDefaultUILanguage;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Lang {
    Es,
    En,
}

pub fn lang() -> Lang {
    // SAFETY: no preconditions. 0x0A is LANG_SPANISH in the low 10 bits.
    if unsafe { GetUserDefaultUILanguage() } & 0x3FF == 0x0A {
        Lang::Es
    } else {
        Lang::En
    }
}

pub struct Text {
    pub lang: Lang,
}

impl Text {
    fn pick(&self, es: &'static str, en: &'static str) -> &'static str {
        match self.lang {
            Lang::Es => es,
            Lang::En => en,
        }
    }

    pub fn share(&self) -> &'static str {
        self.pick("Compartir con la Mac", "Share with the Mac")
    }
    pub fn main_computer(&self) -> &'static str {
        self.pick("Equipo principal", "Main computer")
    }
    pub fn this_laptop(&self) -> &'static str {
        self.pick("Esta laptop (próximamente)", "This laptop (coming soon)")
    }
    pub fn the_mac(&self) -> &'static str {
        self.pick("La Mac", "The Mac")
    }
    pub fn pair(&self) -> &'static str {
        self.pick("Emparejar una Mac", "Pair a Mac")
    }
    pub fn make_private(&self) -> &'static str {
        self.pick(
            "Marcar la red como privada…",
            "Mark the network as private…",
        )
    }
    pub fn quit(&self) -> &'static str {
        self.pick("Salir", "Quit")
    }

    pub fn status(&self, s: &Status, admin: bool, public: bool, listen_failed: bool) -> String {
        if listen_failed {
            return self
                .pick(
                    "No se pudo abrir la conexión: otro programa usa el puerto 47811",
                    "Could not open the connection: another program uses port 47811",
                )
                .into();
        }
        let base: &str = match s {
            Status::Off => self.pick("Crosspad está apagado", "Crosspad is off"),
            Status::Waiting { paired: false } => {
                self.pick("Ninguna Mac emparejada", "No Mac paired yet")
            }
            Status::Waiting { paired: true } => {
                self.pick("Esperando a la Mac", "Waiting for the Mac")
            }
            Status::Pairing { code: None } => self.pick(
                "Esperando a la Mac para emparejar (2 minutos)",
                "Waiting for the Mac to pair (2 minutes)",
            ),
            Status::Pairing { code: Some(_) } => self.pick(
                "Compara el código con la Mac",
                "Compare the code with the Mac",
            ),
            Status::Connected { blocked: true, .. } if admin => self.pick(
                "Windows no deja controlar esta ventana de administrador",
                "Windows does not allow control of this administrator window",
            ),
            Status::Connected { blocked: true, .. } => self.pick(
                "Windows no deja controlar esta pantalla ahora",
                "Windows does not allow control of this screen right now",
            ),
            Status::Connected {
                refused: Some(Refusal::NeedsPermission),
                ..
            } => self.pick(
                "Permite el control desde la Mac",
                "Allow control in the Mac app",
            ),
            Status::Connected {
                phase: Phase::Active,
                ..
            } => self.pick(
                "La Mac está usando esta laptop",
                "The Mac is using this laptop",
            ),
            Status::Connected {
                main: Main::Mac, ..
            } => self.pick("La Mac es la principal", "The Mac is the main computer"),
            Status::Connected { main: Main::Pc, .. } => self.pick(
                "Esta laptop es la principal",
                "This laptop is the main computer",
            ),
        };
        let public_note = match (public, s) {
            (true, Status::Off) => "",
            (true, _) => self.pick(
                " · La red es pública: la Mac no puede conectarse",
                " · The network is public: the Mac cannot connect",
            ),
            _ => "",
        };
        format!("{base}{public_note}")
    }

    pub fn code_title(&self, code: &str) -> String {
        let spaced = if code.len() == 6 {
            format!("{} {}", &code[..3], &code[3..])
        } else {
            code.into()
        };
        match self.lang {
            Lang::Es => format!("Código: {spaced}"),
            Lang::En => format!("Code: {spaced}"),
        }
    }
    pub fn code_body(&self) -> &'static str {
        self.pick(
            "Comprueba que la Mac muestre el mismo código. Si coincide, elige «Coincide» aquí y en la Mac.",
            "Check that the Mac shows the same code. If it does, choose Match here and on the Mac.",
        )
    }
    pub fn code_waiting(&self) -> &'static str {
        self.pick(
            "Esperando la confirmación de la Mac…",
            "Waiting for the Mac to confirm…",
        )
    }
    pub fn matches(&self) -> &'static str {
        self.pick("Coincide", "Match")
    }

    pub fn firewall_title(&self) -> &'static str {
        self.pick("Antes de emparejar", "Before pairing")
    }
    pub fn firewall_body(&self) -> &'static str {
        self.pick(
            "Para que la Mac encuentre esta laptop, Windows preguntará si Crosspad puede usar la red. Elige «Permitir». Crosspad solo se conecta en redes privadas, como la de tu casa.",
            "So the Mac can find this laptop, Windows will ask whether Crosspad may use the network. Choose Allow. Crosspad only connects on private networks, such as your home network.",
        )
    }
    pub fn continue_label(&self) -> &'static str {
        self.pick("Continuar", "Continue")
    }

    pub fn public_title(&self) -> &'static str {
        self.pick("La red es pública", "The network is public")
    }
    pub fn public_body(&self) -> &'static str {
        self.pick(
            "Esta red está marcada como pública, así que la Mac no puede conectarse. Si es tu red de confianza, márcala como privada en Configuración y vuelve a elegir «Emparejar una Mac».",
            "This network is marked as public, so the Mac cannot connect. If you trust it, mark it as private in Settings, then choose Pair a Mac again.",
        )
    }
    pub fn open_settings(&self) -> &'static str {
        self.pick("Abrir Configuración", "Open Settings")
    }

    pub fn paired_title(&self) -> &'static str {
        self.pick("Mac emparejada", "Mac paired")
    }
    pub fn paired_body(&self) -> &'static str {
        self.pick(
            "Lleva el cursor de la Mac hacia el borde de esta laptop para pasar.",
            "Move the Mac's cursor to the edge facing this laptop to cross over.",
        )
    }
    pub fn not_paired_title(&self) -> &'static str {
        self.pick("No se completó el emparejamiento", "Pairing did not finish")
    }
    pub fn not_paired_body(&self) -> &'static str {
        self.pick(
            "No se guardó nada. Vuelve a elegir «Emparejar una Mac» para intentarlo de nuevo.",
            "Nothing was saved. Choose Pair a Mac to try again.",
        )
    }
    pub fn not_saved_title(&self) -> &'static str {
        self.pick(
            "No se pudo guardar el emparejamiento",
            "The pairing could not be saved",
        )
    }
    pub fn not_saved_body(&self) -> &'static str {
        self.pick(
            "Windows no dejó guardar los datos de Crosspad, así que esta Mac no quedó emparejada. Revisa que haya espacio en el disco y vuelve a elegir «Emparejar una Mac».",
            "Windows did not let Crosspad save its data, so this Mac is not paired. Check that the disk has free space, then choose Pair a Mac again.",
        )
    }
    pub fn stopped(&self) -> &'static str {
        self.pick(
            "Crosspad dejó de funcionar. Sal y vuelve a abrirlo.",
            "Crosspad stopped working. Quit and open it again.",
        )
    }
    pub fn startup_failed(&self) -> &'static str {
        self.pick("Crosspad no pudo iniciar", "Crosspad could not start")
    }
}
