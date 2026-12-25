//! What the person reads, in Spanish or English by the Windows display language.

use crosspad_core::frame::{Edge, Main, Refusal};
use crosspad_core::pc::{Phase, Status};

use crate::net::Shared;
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
        self.pick("Esta laptop", "This laptop")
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
    pub fn autostart(&self) -> &'static str {
        self.pick("Abrir al iniciar Windows", "Open when Windows starts")
    }
    pub fn autostart_failed_title(&self) -> &'static str {
        self.pick(
            "No se pudo cambiar el inicio automático",
            "Automatic start could not be changed",
        )
    }
    pub fn autostart_failed_body(&self) -> &'static str {
        self.pick(
            "Windows no dejó guardar el cambio. Puedes hacerlo en Configuración, en Aplicaciones, Inicio.",
            "Windows did not let Crosspad save the change. You can do it in Settings, under Apps, Startup.",
        )
    }
    pub fn quit(&self) -> &'static str {
        self.pick("Salir", "Quit")
    }

    pub fn status(&self, s: &Shared, admin: bool, public: bool) -> String {
        if s.listen_failed {
            return self
                .pick(
                    "No se pudo abrir la conexión: otro programa usa el puerto 47811",
                    "Could not open the connection: another program uses port 47811",
                )
                .into();
        }
        let base: &str = match &s.status {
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
                refused: Some(Refusal::Locked),
                ..
            } => self.pick(
                "La Mac está bloqueada. Desbloquéala y vuelve a elegir",
                "The Mac is locked. Unlock it and choose again",
            ),
            Status::Connected {
                phase: Phase::Remote,
                ..
            } => self.pick(
                "El cursor está en la Mac. Para traerlo: Ctrl + Alt + Esc",
                "The cursor is on the Mac. To bring it back: Ctrl + Alt + Esc",
            ),
            Status::Connected {
                main: Main::Mac, ..
            } => self.pick("La Mac es la principal", "The Mac is the main computer"),
            Status::Connected { main: Main::Pc, .. } => self.how_to_cross(s),
        };
        let public_note = match (public, &s.status) {
            (true, Status::Off) => "",
            (true, _) => self.pick(
                " · La red es pública: la Mac no puede conectarse",
                " · The network is public: the Mac cannot connect",
            ),
            _ => "",
        };
        format!("{base}{public_note}")
    }

    /// This laptop is the main one and its cursor is here: what to do to reach the Mac.
    fn how_to_cross(&self, s: &Shared) -> &'static str {
        if s.hooks_failed {
            return self.pick(
                "Windows no dejó compartir este teclado y mouse. Sal y vuelve a abrir Crosspad",
                "Windows did not let this keyboard and mouse be shared. Quit and open Crosspad again",
            );
        }
        if !s.mac_accepts {
            return self.pick(
                "La Mac no acepta el cursor ahora: está bloqueada o apagada",
                "The Mac does not accept the cursor right now: it is locked or switched off",
            );
        }
        match s.toward {
            Some(Edge::Left) => self.pick(
                "Lleva el cursor al borde izquierdo para pasar a la Mac",
                "Push the cursor against the left edge to reach the Mac",
            ),
            Some(Edge::Right) => self.pick(
                "Lleva el cursor al borde derecho para pasar a la Mac",
                "Push the cursor against the right edge to reach the Mac",
            ),
            None => self.pick(
                "Ubica esta laptop junto a la Mac en «Ordenar equipos» de la Mac",
                "Place this laptop beside the Mac in the Mac app's arrangement window",
            ),
        }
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::net::Exposure;

    fn connected(main: Main, phase: Phase) -> Shared {
        Shared {
            status: Status::Connected {
                main,
                phase,
                refused: None,
                blocked: false,
            },
            paired: true,
            main,
            toward: Some(Edge::Left),
            mac_accepts: true,
            hooks_failed: false,
            exposure: Exposure::Network,
            listen_failed: false,
            code: None,
            pairing_saved: None,
        }
    }

    fn es(s: &Shared, admin: bool) -> String {
        Text { lang: Lang::Es }.status(s, admin, false)
    }

    #[test]
    fn the_status_says_who_is_the_main_one_and_what_to_do() {
        let mac = connected(Main::Mac, Phase::Idle);
        assert_eq!(es(&mac, false), "La Mac es la principal");
        let mut pc = connected(Main::Pc, Phase::Idle);
        assert!(es(&pc, false).contains("borde izquierdo"));
        pc.toward = Some(Edge::Right);
        assert!(es(&pc, false).contains("borde derecho"));
        pc.mac_accepts = false;
        assert!(es(&pc, false).contains("no acepta"));
        let away = connected(Main::Pc, Phase::Remote);
        assert!(es(&away, false).contains("Ctrl + Alt + Esc"));
    }

    #[test]
    fn a_blocked_screen_says_why() {
        let mut s = connected(Main::Mac, Phase::Idle);
        s.status = Status::Connected {
            main: Main::Mac,
            phase: Phase::Idle,
            refused: None,
            blocked: true,
        };
        assert_eq!(
            es(&s, true),
            "Windows no deja controlar esta ventana de administrador"
        );
        assert_ne!(es(&s, false), es(&s, true));
    }

    #[test]
    fn every_status_fits_in_the_tray_tooltip() {
        // Windows cuts it at 127 characters, and "Crosspad: " goes first.
        for lang in [Lang::Es, Lang::En] {
            for toward in [None, Some(Edge::Left), Some(Edge::Right)] {
                for (hooks_failed, mac_accepts) in [(false, true), (false, false), (true, true)] {
                    let s = Shared {
                        toward,
                        hooks_failed,
                        mac_accepts,
                        ..connected(Main::Pc, Phase::Idle)
                    };
                    let line = Text { lang }.status(&s, false, false);
                    assert!(line.chars().count() <= 117, "{line}");
                }
            }
        }
    }
}
