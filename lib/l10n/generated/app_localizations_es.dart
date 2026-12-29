// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get vpnDisclosure_title => 'Protege tu conexión';

  @override
  String get vpnDisclosure_body =>
      'FuzeVPN utiliza el servicio VPN de Android (VpnService) para crear un túnel cifrado entre este dispositivo y los servidores de FuzeVPN.';

  @override
  String get vpnDisclosure_dataBody =>
      'Mientras la VPN está activa, el tráfico de Internet de tus aplicaciones, las direcciones de destino y las solicitudes DNS pasan por este túnel para encaminar tu conexión, incluso cuando FuzeVPN está en segundo plano.';

  @override
  String get vpnDisclosure_statusBody =>
      'La aplicación utiliza el estado de la conexión, su duración y la cantidad de datos transferidos para mostrar tu conexión VPN. Puedes detenerla en cualquier momento.';

  @override
  String get vpnDisclosure_privacy => 'Privacidad';

  @override
  String get vpnDisclosure_accept => 'Aceptar y continuar';

  @override
  String get vpnDisclosure_decline => 'Ahora no';

  @override
  String get accountRestoration_title => 'Cuenta no disponible temporalmente';

  @override
  String get accountRestoration_message =>
      'Tu sesión se ha conservado. Reintenta para recuperar tu cuenta; puedes seguir gestionando la conexión VPN aquí.';

  @override
  String get action_retry => 'Reintentar';

  @override
  String get session_endingTitle => 'Cerrando la sesión';

  @override
  String get session_ending =>
      'Cerrando la sesión: deteniendo la VPN y borrando los datos de la sesión…';

  @override
  String get session_stopFailed =>
      'No se ha confirmado la detención de la VPN. Reintenta antes de iniciar sesión.';

  @override
  String get session_cleanupFailed =>
      'La VPN está detenida, pero no se ha confirmado el borrado de la sesión. Reintenta la limpieza.';

  @override
  String get session_retryStop => 'Reintentar detención';

  @override
  String get session_retryCleanup => 'Reintentar limpieza';

  @override
  String get session_resetStorage => 'Restablecer los datos locales';

  @override
  String get session_resetStorageWarning =>
      'No se pueden leer los datos almacenados. Esta acción borrará de forma permanente los datos de la app en este dispositivo, incluidas las claves de la VPN y el acceso como invitado. No se eliminará tu cuenta ni se cancelará tu suscripción.';

  @override
  String get appTitle => 'FuzeVPN';

  @override
  String get startup => 'Preparando FuzeVPN de forma segura…';

  @override
  String get nav_connection => 'Conexión';

  @override
  String get nav_locations => 'Ubicaciones';

  @override
  String get nav_account => 'Cuenta';

  @override
  String get nav_devices => 'Dispositivos';

  @override
  String get nav_settings => 'Ajustes';

  @override
  String get action_refresh => 'Actualizar';

  @override
  String get auth_tab_login => 'Iniciar sesión';

  @override
  String get auth_tab_register => 'Registrarse';

  @override
  String get auth_stepAccount => 'Cuenta';

  @override
  String get auth_stepIdentity => 'Identidad';

  @override
  String get auth_stepAddress => 'Dirección y acuerdos';

  @override
  String auth_stepProgress(Object current, Object total) {
    return 'Paso $current de $total';
  }

  @override
  String get auth_tagline => 'Tu VPN, sin complicaciones.';

  @override
  String get auth_keysLocal =>
      'Tus claves privadas de VPN permanecen en este dispositivo.';

  @override
  String get form_email => 'Correo electrónico';

  @override
  String get form_password => 'Contraseña';

  @override
  String get form_showPassword => 'Mostrar contraseña';

  @override
  String get form_hidePassword => 'Ocultar contraseña';

  @override
  String get form_passwordMin =>
      'De 8 a 72 bytes UTF-8. Algunos caracteres ocupan varios bytes.';

  @override
  String get form_firstName => 'Nombre';

  @override
  String get form_lastName => 'Apellido';

  @override
  String get form_phone => 'Teléfono (+33612345678)';

  @override
  String get form_address => 'Dirección';

  @override
  String get form_address2 => 'Complemento de dirección (opcional)';

  @override
  String get form_postalCode => 'Código postal';

  @override
  String get form_city => 'Ciudad';

  @override
  String get form_country => 'Código de país (p. ej., ES)';

  @override
  String get action_login => 'Iniciar sesión';

  @override
  String get action_createAccount => 'Crear una cuenta';

  @override
  String get action_createMyAccount => 'Crear mi cuenta';

  @override
  String get action_next => 'Continuar';

  @override
  String get action_previous => 'Atrás';

  @override
  String get action_forgotPassword => '¿Olvidaste la contraseña?';

  @override
  String get auth_noAccount => '¿Aún no tienes cuenta?';

  @override
  String get auth_requiredInformation => 'Crea tu cuenta en tres pasos.';

  @override
  String get auth_termsPrefix => 'Acepto los ';

  @override
  String get auth_termsLink => 'términos de uso';

  @override
  String get auth_privacyPrefix => 'Acepto la ';

  @override
  String get auth_privacyLink => 'política de privacidad';

  @override
  String get auth_consentRequired =>
      'Tu consentimiento es necesario para crear una cuenta.';

  @override
  String get validation_required => 'Este campo es obligatorio.';

  @override
  String get validation_email => 'Introduce una dirección de correo válida.';

  @override
  String get validation_password =>
      'La contraseña es demasiado corta: al menos 8 bytes UTF-8.';

  @override
  String get validation_passwordTooLong =>
      'La contraseña es demasiado larga: como máximo 72 bytes UTF-8.';

  @override
  String get validation_phone =>
      'Usa el formato internacional, por ejemplo +33612345678.';

  @override
  String get validation_country =>
      'Usa un código de país de dos letras, por ejemplo FR.';

  @override
  String get passwordReset_title => 'Restablecer contraseña';

  @override
  String get passwordReset_description =>
      'Introduce el correo de tu cuenta para solicitar un enlace de recuperación.';

  @override
  String get passwordReset_send => 'Enviar enlace';

  @override
  String get connection_title => 'Tu conexión';

  @override
  String get connection_subtitle => 'Elige una ubicación y activa tu VPN.';

  @override
  String get connection_prepare => '¿Listo para conectarte?';

  @override
  String get connection_advancedOptions => 'Opciones avanzadas';

  @override
  String get splitTunnel_title => 'Aplicaciones fuera de la VPN';

  @override
  String get splitTunnel_allInVpn => 'Todas las aplicaciones usan la VPN.';

  @override
  String get splitTunnel_intro =>
      'Las aplicaciones marcadas no usan la VPN: se conectan a través de tu red habitual, con tu dirección IP real. FuzeVPN siempre permanece en la VPN.';

  @override
  String get splitTunnel_search => 'Buscar una aplicación';

  @override
  String get splitTunnel_loading => 'Cargando aplicaciones…';

  @override
  String get splitTunnel_loadFailed =>
      'No se pudo cargar la lista de aplicaciones. Inténtalo de nuevo.';

  @override
  String get splitTunnel_saveFailed =>
      'No se pudo guardar esta elección. Inténtalo de nuevo.';

  @override
  String get splitTunnel_noApps => 'No se encontraron aplicaciones.';

  @override
  String get splitTunnel_reconnectMessage =>
      'La conexión actual mantiene la lista con la que se inició. La nueva lista se aplica a partir de la próxima conexión, o ahora mismo si te reconectas.';

  @override
  String get splitTunnel_reconnect => 'Reconectar';

  @override
  String get splitTunnel_lockdownActive =>
      '« Bloquear conexiones sin VPN » está activado en Android: las aplicaciones marcadas no tienen ningún acceso a Internet.';

  @override
  String get splitTunnel_lockdownNote =>
      'Si « Bloquear conexiones sin VPN » está activado en Android, las aplicaciones marcadas no tienen ningún acceso a Internet.';

  @override
  String get connection_location => 'Ubicación';

  @override
  String get connection_chooseLocation => 'Elige una ubicación';

  @override
  String get connection_protocol => 'Protocolo';

  @override
  String get connection_protocolAutomatic => 'Automático';

  @override
  String get connection_protocolAutomaticHint =>
      'Recomendado. Si la conexión falla o deja de responder, FuzeVPN puede probar otro protocolo. No tienes que configurar nada.';

  @override
  String get connection_protocolWireGuardHint =>
      'El más rápido. Conexión casi instantánea y altas velocidades, con cifrado moderno: la opción ideal para el día a día, el streaming y los juegos.';

  @override
  String get connection_protocolOpenVpnHint =>
      'La apuesta segura. Un protocolo probado durante más de veinte años, auditado en varias ocasiones y reconocido por su fiabilidad.';

  @override
  String get connection_protocolStealth => 'Stealth';

  @override
  String get connection_protocolStealthHint =>
      'Como último recurso, para redes que bloquean todas las VPN. Más lento que los demás protocolos: úsalo solo si ningún otro logra conectarse.';

  @override
  String get connection_protocolAmneziaWgHint =>
      'Para redes que bloquean WireGuard. Elígelo solo si no consigues conectarte de otra forma.';

  @override
  String get connection_renewAmneziaTitle =>
      '¿Renovar la identidad de AmneziaWG?';

  @override
  String get connection_renewAmneziaBody =>
      'Se ha revocado el acceso a AmneziaWG. Para volver a conectarte, FuzeVPN creará un nuevo par de claves en este dispositivo.';

  @override
  String get connection_amneziaActivating =>
      'Se está activando tu perfil de AmneziaWG. Vuelve a intentarlo en unos instantes.';

  @override
  String get connection_amneziaConflict =>
      'Este dispositivo tiene otro perfil de AmneziaWG asociado. Elimina el anterior antes de crear uno nuevo.';

  @override
  String get connection_amneziaTimeout =>
      'No se pudo establecer la conexión con AmneziaWG. Prueba con otro protocolo u otra red.';

  @override
  String get connection_amneziaRemoved =>
      'Se ha eliminado el perfil de AmneziaWG y se ha borrado su clave de este dispositivo.';

  @override
  String get connection_connect => 'Conectar';

  @override
  String get connection_connecting => 'Conectando…';

  @override
  String get connection_disconnect => 'Desconectar';

  @override
  String get connection_disconnecting => 'Desconectando';

  @override
  String get connection_locationChange => 'Cambiando ubicación…';

  @override
  String connection_unavailable(Object protocol) {
    return '$protocol no disponible';
  }

  @override
  String get connection_activeLocation => 'Ubicación activa';

  @override
  String get connection_duration => 'Duración';

  @override
  String get connection_received => 'Recibidos';

  @override
  String get connection_sent => 'Enviados';

  @override
  String get connection_lastHandshake => 'Último intercambio seguro';

  @override
  String connection_handshakeAgo(Object duration) {
    return 'Hace $duration';
  }

  @override
  String get verification_title => 'Confirma tu correo electrónico';

  @override
  String get verification_message =>
      'Confirma tu correo para usar la VPN en este dispositivo.';

  @override
  String get verification_resend => 'Reenviar correo';

  @override
  String get verification_requestReceived => 'Hemos recibido tu solicitud.';

  @override
  String get migration_title => 'Cambio de ubicación';

  @override
  String get migration_draining => 'Preparando el cambio de ubicación…';

  @override
  String get migration_activating => 'Activando el nuevo servidor…';

  @override
  String get migration_ready => 'Ubicación actualizada.';

  @override
  String get migration_blocked =>
      'El cambio de ubicación requiere intervención del servidor. Inténtalo más tarde o contacta con soporte.';

  @override
  String get migration_progress => 'Progreso del cambio de ubicación';

  @override
  String migration_retryDelay(Object seconds) {
    return 'Espera entre comprobaciones: $seconds s.';
  }

  @override
  String get migration_resume => 'Reanudar el cambio';

  @override
  String get status_authorizing => 'Permiso necesario';

  @override
  String get status_authorizingDetail =>
      'Acepta la solicitud de Android para permitir la VPN.';

  @override
  String get status_preparing => 'Preparando';

  @override
  String get status_preparingDetail => 'Preparando tu conexión segura.';

  @override
  String get status_reconnecting => 'Reconectando…';

  @override
  String get status_reconnectingDetail =>
      'Conexión interrumpida. El tráfico sigue bloqueado hasta que la VPN se reconecte.';

  @override
  String get status_connecting => 'Conectando';

  @override
  String get status_connectingDetail => 'Conectando al servidor VPN…';

  @override
  String get status_connected => 'Conectado';

  @override
  String get status_connectedDetail => 'Tu conexión VPN está activa.';

  @override
  String get status_disconnecting => 'Desconectando';

  @override
  String get status_disconnectingDetail => 'Tu conexión VPN se está cerrando.';

  @override
  String get status_error => 'Conexión no disponible';

  @override
  String get status_errorDetail =>
      'La conexión VPN no está confirmada. Inténtalo de nuevo.';

  @override
  String get status_vpnRevokedDetail =>
      'Otra VPN ha tomado el relevo o la VPN se detuvo en los ajustes de Android. Toca Conectar para reanudar.';

  @override
  String get status_otherVpnDetail =>
      'Hay otra VPN activa. Si está configurada como « VPN siempre activada », desactívalo en los ajustes de VPN de Android.';

  @override
  String get status_unprotectedDetail =>
      'La VPN no está conectada: tu tráfico no está protegido.';

  @override
  String get status_idle => 'Desconectado';

  @override
  String get status_idleDetail => 'Conecta la VPN para proteger tu conexión.';

  @override
  String get trust_note =>
      'Cerrar la aplicación no detiene la VPN. Para detenerla, pulsa Desconectar.';

  @override
  String get locations_none => 'No hay ubicaciones disponibles por el momento.';

  @override
  String get locations_available => 'Elige tu próxima ubicación.';

  @override
  String get locations_selected => 'Ubicación seleccionada';

  @override
  String get locations_select => 'Elegir esta ubicación';

  @override
  String get locations_lockedTunnel =>
      'Desconecta la VPN para cambiar de ubicación.';

  @override
  String get locations_lockedMigration =>
      'Espera a que termine el cambio de ubicación.';

  @override
  String get devices_title => 'Tus dispositivos';

  @override
  String devices_used(Object count, Object limit) {
    return '$count / $limit dispositivos';
  }

  @override
  String get devices_refresh => 'Actualizar dispositivos';

  @override
  String get devices_empty => 'Aún no hay dispositivos VPN registrados.';

  @override
  String get devices_firstConnection =>
      'Este dispositivo se añadirá en la primera conexión.';

  @override
  String get devices_thisDevice => 'Este dispositivo';

  @override
  String devices_added(Object date) {
    return 'Añadido el $date';
  }

  @override
  String get devices_unnamed => 'Dispositivo sin nombre';

  @override
  String get action_remove => 'Eliminar';

  @override
  String get settings_title => 'Ajustes';

  @override
  String get settings_subtitle =>
      'Tus preferencias y tu cuenta, en un solo lugar.';

  @override
  String get settings_appearance => 'Apariencia';

  @override
  String get settings_language => 'Idioma';

  @override
  String get settings_languageDescription =>
      'El idioma elegido también se usa en las notificaciones de VPN.';

  @override
  String get settings_account => 'Cuenta';

  @override
  String get settings_signOut => 'Cerrar sesión';

  @override
  String get settings_privacy => 'Política de privacidad';

  @override
  String get settings_terms => 'Términos de uso';

  @override
  String get settings_security => 'Seguridad y transparencia';

  @override
  String get settings_licenses => 'Licencias de componentes';

  @override
  String get settings_licensesDetail => 'Software utilizado en la aplicación';

  @override
  String settings_licensesLegalese(String url) {
    return 'Código fuente de la aplicación y de sus componentes con licencia MPL-2.0: $url';
  }

  @override
  String get settings_background =>
      'La VPN puede funcionar en segundo plano. Al renovar el certificado de OpenVPN, la conexión puede interrumpirse y tardar en restablecerse. Para detenerla, pulsa Desconectar en la pestaña Conexión.';

  @override
  String get theme_system => 'Sistema';

  @override
  String get theme_light => 'Claro';

  @override
  String get theme_dark => 'Oscuro';

  @override
  String get language_system => 'Idioma del dispositivo';

  @override
  String get language_fr => 'Français';

  @override
  String get language_en => 'English';

  @override
  String get language_es => 'Español';

  @override
  String get language_de => 'Deutsch';

  @override
  String get dialog_removeDevice => '¿Eliminar este dispositivo?';

  @override
  String get dialog_removeCurrent =>
      'Este dispositivo se desconectará de la VPN y perderá el acceso. Sus datos de conexión VPN se borrarán tras la confirmación del servidor.';

  @override
  String dialog_removeOther(Object name) {
    return 'Se revocará el acceso VPN de « $name ». Esta acción no se puede deshacer.';
  }

  @override
  String get dialog_signOut => '¿Cerrar sesión?';

  @override
  String get dialog_signOutMessage =>
      'La VPN se detendrá y tendrás que iniciar sesión de nuevo. Las claves VPN cifradas permanecerán en este dispositivo para la próxima conexión.';

  @override
  String get action_cancel => 'Cancelar';

  @override
  String get action_close => 'Cerrar';

  @override
  String get action_copy => 'Copiar';

  @override
  String get action_copied => 'Copiado';

  @override
  String get action_copyFailed => 'No se puede copiar';

  @override
  String get action_update => 'Actualizar';

  @override
  String get action_signOut => 'Cerrar sesión';

  @override
  String get notice_close => 'Cerrar mensaje';

  @override
  String get notice_sessionExpired_title => 'Sesión caducada';

  @override
  String get notice_sessionExpired_message =>
      'Tu sesión ha caducado. Vuelve a iniciar sesión.';

  @override
  String get notice_connectionFailed_title => 'Conexión imposible';

  @override
  String get notice_invalidCredentials_message =>
      'El correo o la contraseña son incorrectos.';

  @override
  String get notice_emailVerification_title => 'Confirma tu correo electrónico';

  @override
  String get notice_emailVerification_message =>
      'Confirma tu correo antes de añadir un dispositivo VPN.';

  @override
  String get notice_rateLimited_title => 'Demasiados intentos';

  @override
  String get notice_deviceLimit_title => 'Límite de dispositivos alcanzado';

  @override
  String get notice_deviceLimit_message =>
      'Elimina un dispositivo existente antes de añadir otro.';

  @override
  String get notice_identityRenewal_title => 'La identidad VPN debe renovarse';

  @override
  String get notice_identityRenewal_message =>
      'Esta identidad se eliminó. Crea una nueva identidad local.';

  @override
  String get notice_migrationPending_title => 'Cambio de ubicación en curso';

  @override
  String get notice_migrationPending_message =>
      'Ya hay un cambio de ubicación en curso.';

  @override
  String get notice_migrationBlocked_title => 'Cambio de ubicación bloqueado';

  @override
  String get notice_migrationBlocked_message =>
      'El cambio de ubicación requiere intervención del servidor. Inténtalo más tarde o contacta con soporte.';

  @override
  String get notice_targetUnavailable_title =>
      'Servidor temporalmente no disponible';

  @override
  String get notice_targetUnavailable_message =>
      'Este servidor no está disponible temporalmente.';

  @override
  String get notice_networkUnavailable_title =>
      'Conexión a Internet no disponible';

  @override
  String get notice_networkUnavailable_message =>
      'Comprueba tu conexión e inténtalo de nuevo.';

  @override
  String get notice_permissionDenied_title => 'Permiso VPN denegado';

  @override
  String get notice_permissionDenied_message =>
      'Vuelve a conectar y acepta la solicitud de permiso de Android.';

  @override
  String get notice_wireguardTimeout_title => 'El servidor no responde';

  @override
  String get notice_wireguardTimeout_message =>
      'La conexión WireGuard tardó demasiado. Inténtalo de nuevo o elige otra ubicación.';

  @override
  String get notice_tlsFailed_title => 'Conexión segura rechazada';

  @override
  String get notice_tlsFailed_message =>
      'El servidor no aceptó la conexión OpenVPN. Inténtalo de nuevo. Si el problema persiste, ejecuta un diagnóstico.';

  @override
  String get notice_tunRejected_title => 'Android rechazó la interfaz VPN';

  @override
  String get notice_tunRejected_message =>
      'Android rechazó la configuración de red solicitada por OpenVPN.';

  @override
  String get notice_openvpnStart_title => 'No se pudo iniciar OpenVPN';

  @override
  String get notice_openvpnStart_message =>
      'El motor OpenVPN no pudo terminar de iniciarse. Inténtalo de nuevo. Si el problema persiste, contacta con soporte.';

  @override
  String notice_diagnosticCode(Object code) {
    return 'Código de diagnóstico: $code';
  }

  @override
  String get notice_generic_title => 'No se pudo conectar a la VPN';

  @override
  String get notice_generic_message =>
      'Se produjo un error. Inténtalo más tarde.';

  @override
  String notice_controller_title(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'account_created_email_unavailable': 'Cuenta creada',
      'password_reset_sent': 'Solicitud de restablecimiento recibida',
      'verification_email_sent': 'Correo de verificación enviado',
      'location_migration_pending': 'Cambio de ubicación en curso',
      'vpn_sign_in_required': 'Inicio de sesión necesario',
      'protocol_unavailable_at_location': 'Protocolo no disponible',
      'vpn_permission_denied': 'Permiso VPN rechazado',
      'vpn_permission_other_vpn': 'Hay otra VPN activa',
      'revoked_identity_device_limit': 'Límite de dispositivos alcanzado',
      'tunnel_start_unexpected': 'No se pudo iniciar la VPN',
      'flutter_disconnect_timeout': 'Desconexión no confirmada',
      'flutter_disconnect_unexpected': 'No se pudo desconectar',
      'device_revoked': 'Dispositivo eliminado',
      'revoke_unexpected': 'No se pudo eliminar el dispositivo',
      'identity_renewal_unexpected': 'No se pudo renovar la identidad',
      'openvpn_renewal_unexpected': 'No se pudo renovar OpenVPN',
      'location_migration_blocked': 'Cambio de ubicación bloqueado',
      'location_migration_slow': 'Cambio todavía en curso',
      'location_migration_conflict':
          'Hay que actualizar el cambio de ubicación',
      'location_migration_verification_failed':
          'Cambio de ubicación no confirmado',
      'location_migration_device_changed':
          'Dispositivo modificado durante el cambio',
      'tunnel_stop_failed': 'Cambio no disponible',
      'device_clock_ahead': 'Hora del dispositivo adelantada',
      'stealth_preference_unavailable': 'Stealth no disponible',
      'stealth_update_required': 'Actualización necesaria para Stealth',
      'other': 'Operación fallida',
    });
    return '$_temp0';
  }

  @override
  String notice_controller_message(String code, String target) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'account_created_email_unavailable':
          'La cuenta se creó, pero no se pudo enviar el correo de verificación. Usa la opción de reenvío de la aplicación.',
      'password_reset_sent':
          'Hemos recibido tu solicitud. Si existe una cuenta con esta dirección, es posible que recibas un correo. Revisa también la carpeta de correo no deseado.',
      'verification_email_sent':
          'Se acaba de enviar un nuevo correo de verificación.',
      'location_migration_pending':
          'Todavía se está preparando el traslado a $target. Puedes reanudarlo sin volver a crear el dispositivo.',
      'vpn_sign_in_required':
          'Inicia sesión en tu cuenta antes de iniciar la VPN.',
      'protocol_unavailable_at_location':
          'La ubicación no ofrece el protocolo seleccionado. Actualiza las ubicaciones o elige otro protocolo.',
      'vpn_permission_denied':
          'Android rechazó el permiso VPN. Inicia de nuevo la conexión y acepta la solicitud del sistema.',
      'vpn_permission_other_vpn':
          'Android no dio a FuzeVPN el permiso VPN porque otra app de VPN está activa. Si está configurada como « VPN siempre activada », desactívalo en los ajustes de VPN de Android y vuelve a intentarlo.',
      'revoked_identity_device_limit':
          'Se retiró el acceso VPN de este dispositivo y se alcanzó el límite de dispositivos. Retira uno en Cuenta → Gestionar mis dispositivos.',
      'tunnel_start_unexpected':
          'Un error inesperado interrumpió la preparación del túnel. Consulta el código de diagnóstico e inténtalo de nuevo.',
      'flutter_disconnect_timeout':
          'Android no confirmó a tiempo que la VPN se hubiera detenido. Intenta detenerla de nuevo.',
      'flutter_disconnect_unexpected':
          'Un error inesperado impidió confirmar la detención del túnel.',
      'device_revoked': 'Se revocó el acceso VPN del dispositivo.',
      'revoke_unexpected':
          'No se pudo eliminar el dispositivo. Actualiza la lista e inténtalo de nuevo.',
      'identity_renewal_unexpected':
          'No se pudo crear la nueva identidad VPN. Actualiza los dispositivos e inténtalo de nuevo.',
      'openvpn_renewal_unexpected':
          'No se pudo renovar el perfil OpenVPN. Inténtalo de nuevo o consulta el código de diagnóstico.',
      'location_migration_blocked':
          'El servidor no puede terminar este cambio ahora. Se conservaron el dispositivo y su identidad local.',
      'location_migration_slow':
          'El servidor todavía prepara el traslado a $target. Usa Reanudar dentro de unos instantes.',
      'location_migration_conflict':
          'Actualiza los dispositivos e intenta de nuevo el cambio de ubicación.',
      'location_migration_verification_failed':
          'El servidor no confirmó la nueva ubicación. Se conservó la identidad local anterior.',
      'location_migration_device_changed':
          'El dispositivo devuelto por el servidor ya no coincide con el del cambio. Actualiza los dispositivos antes de reintentarlo.',
      'tunnel_stop_failed':
          'El túnel anterior debe estar totalmente detenido antes de la nueva conexión.',
      'device_clock_ahead':
          'La hora de este dispositivo parece estar adelantada. Activa la fecha y hora automáticas para mantener la sesión iniciada.',
      'stealth_preference_unavailable':
          'Stealth no está disponible en este momento. Inténtalo de nuevo o elige otro protocolo.',
      'stealth_update_required':
          'Stealth necesita una versión más reciente de FuzeVPN. Actualiza la app desde Google Play.',
      'other':
          'No se pudo completar la operación. Inténtalo de nuevo o envía el código de diagnóstico al soporte.',
    });
    return '$_temp0';
  }

  @override
  String notice_api_title(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'unauthorized': 'Sesión caducada',
      'invalid_credentials': 'No se pudo iniciar sesión',
      'email_verification_required': 'Debes confirmar el correo',
      'verification_email_cooldown': 'Correo ya enviado',
      'rate_limited': 'Demasiados intentos',
      'invalid_registration': 'Hay que corregir los datos',
      'email_exists': 'La cuenta ya existe',
      'invalid_profile': 'Perfil no válido',
      'invalid_device': 'Dispositivo no válido',
      'invalid_location': 'Ubicación no disponible',
      'device_limit': 'Límite de dispositivos alcanzado',
      'device_exists': 'Identidad VPN ya utilizada',
      'device_identity_revoked': 'Hay que renovar la identidad VPN',
      'device_location_locked': 'Hay que actualizar el cambio de ubicación',
      'location_migration_pending': 'Cambio de ubicación en curso',
      'location_migration_blocked': 'Cambio de ubicación bloqueado',
      'target_ca_mismatch': 'Servidor OpenVPN incompatible',
      'location_migration_conflict':
          'Hay que actualizar el cambio de ubicación',
      'server_full': 'Servidor completo',
      'capacity_unavailable': 'Ubicación temporalmente no disponible',
      'target_unavailable': 'Servidor temporalmente no disponible',
      'not_found': 'Elemento no encontrado',
      'invalid_openvpn_csr': 'Identidad OpenVPN no válida',
      'openvpn_profile_exists': 'El perfil OpenVPN ya existe',
      'openvpn_profile_revoked': 'Perfil OpenVPN revocado',
      'openvpn_operation_pending': 'Operación OpenVPN en curso',
      'openvpn_operation_terminal': 'Operación OpenVPN interrumpida',
      'openvpn_address_unavailable': 'Dirección OpenVPN no disponible',
      'openvpn_profile_conflict': 'Conflicto OpenVPN',
      'openvpn_signer_unavailable': 'OpenVPN no disponible',
      'email_delivery_unavailable': 'Correo no disponible',
      'invalid_token': 'Enlace no válido',
      'network_unavailable': 'Conexión a Internet no disponible',
      'invalid_json': 'Solicitud no válida',
      'invalid_api_response': 'Respuesta del servidor no válida',
      'ipv6_unavailable': 'IPv6 no disponible',
      'invalid_ip_families': 'Configuración de red rechazada',
      'openvpn_renewal_expired': 'Certificado OpenVPN caducado',
      'network_offline': 'Sin conexión a Internet',
      'network_captive_portal': 'Inicio de sesión en la red necesario',
      'network_unvalidated': 'Red sin Internet',
      'api_unreachable': 'FuzeVPN no responde',
      'guest_checkout_pending': 'Pago en curso',
      'guest_claim_pending': 'Compra pendiente de finalizar',
      'other': 'Servicio no disponible',
    });
    return '$_temp0';
  }

  @override
  String notice_api_message(String code) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'unauthorized': 'Tu sesión ha caducado. Inicia sesión de nuevo.',
      'invalid_credentials':
          'La dirección de correo o la contraseña son incorrectas.',
      'email_verification_required':
          'Confirma tu correo antes de añadir un dispositivo VPN.',
      'invalid_registration':
          'Comprueba los datos y consentimientos solicitados.',
      'email_exists': 'Ya existe una cuenta con esta dirección de correo.',
      'invalid_profile': 'Comprueba la información de tu perfil.',
      'invalid_device':
          'El nombre o la identidad local de este dispositivo no son válidos.',
      'invalid_location':
          'Actualiza la lista de ubicaciones e inténtalo de nuevo.',
      'device_limit': 'Elimina un dispositivo antes de añadir otro.',
      'device_exists': 'Esta identidad VPN ya está vinculada a otra cuenta.',
      'device_identity_revoked':
          'Esta identidad fue eliminada. Hay que crear una nueva identidad local.',
      'device_location_locked':
          'La ubicación de este dispositivo acaba de cambiar. La aplicación reanudará el cambio en curso.',
      'location_migration_pending': 'Ya hay un cambio de ubicación en curso.',
      'location_migration_blocked':
          'El cambio de ubicación requiere una intervención del servidor. Inténtalo más tarde o contacta con soporte.',
      'target_ca_mismatch':
          'Este servidor todavía no es compatible con el perfil OpenVPN actual.',
      'location_migration_conflict':
          'Actualiza los dispositivos e intenta de nuevo el cambio de ubicación.',
      'server_full':
          'Esta ubicación ha alcanzado su límite de conexiones. Elige otra ubicación o inténtalo más tarde.',
      'capacity_unavailable':
          'No podemos confirmar si esta ubicación está disponible ahora. Elige otra ubicación o inténtalo más tarde.',
      'target_unavailable': 'Este servidor no está disponible temporalmente.',
      'not_found': 'Este elemento ya no está disponible en tu cuenta.',
      'invalid_openvpn_csr': 'Elige Automático o WireGuard.',
      'openvpn_profile_exists':
          'Ya existe un perfil OpenVPN para este dispositivo.',
      'openvpn_profile_revoked': 'Renueva el perfil OpenVPN para continuar.',
      'openvpn_operation_pending':
          'El cambio todavía se está propagando. Inténtalo más tarde.',
      'openvpn_operation_terminal': 'Elige Automático o WireGuard.',
      'openvpn_address_unavailable':
          'No hay ninguna dirección OpenVPN disponible ahora.',
      'openvpn_profile_conflict':
          'El perfil ha cambiado. Actualiza los dispositivos e inténtalo de nuevo.',
      'openvpn_signer_unavailable':
          'El servicio OpenVPN no está disponible temporalmente.',
      'email_delivery_unavailable':
          'No se pudo enviar el correo. Inténtalo más tarde.',
      'invalid_token':
          'Este enlace no es válido o ha caducado. Solicita uno nuevo.',
      'network_unavailable':
          'Comprueba tu conexión a Internet e inténtalo de nuevo.',
      'invalid_json': 'Comprueba los datos introducidos e inténtalo de nuevo.',
      'invalid_api_response':
          'El servidor devolvió una respuesta inesperada. Inténtalo más tarde.',
      'ipv6_unavailable':
          'El servidor no puede activar IPv6 en este momento. Reinténtelo más tarde.',
      'invalid_ip_families':
          'La configuración del túnel está incompleta o no coincide con las direcciones autorizadas. Reinténtelo desde la aplicación.',
      'openvpn_renewal_expired':
          'El certificado OpenVPN ha caducado. Inicia una nueva conexión en la aplicación para renovarlo.',
      'network_offline':
          'Comprueba el Wi-Fi o los datos móviles e inténtalo de nuevo.',
      'network_captive_portal':
          'Esta red te pide iniciar sesión en su página web. Inicia sesión e inténtalo de nuevo.',
      'network_unvalidated':
          'Esta red no parece dar acceso a Internet. Prueba otra red.',
      'api_unreachable':
          'FuzeVPN no responde desde esta red. Inténtalo más tarde o usa otra red.',
      'guest_checkout_pending':
          'Hay un pago en curso en el sitio web para esta dirección. Vuelve a intentarlo cuando termine.',
      'guest_claim_pending':
          'Una compra hecha en el sitio web está pendiente de finalizar para esta dirección. Abre el enlace que recibiste por correo electrónico o contacta con el equipo de soporte.',
      'other': 'Se produjo un error del servidor. Inténtalo más tarde.',
    });
    return '$_temp0';
  }

  @override
  String get notice_apiUnreachable_stealth =>
      'FuzeVPN no responde desde esta red. Elige el protocolo Automático o Stealth para conectarte de todos modos.';

  @override
  String get notice_retryLater =>
      'Vuelve a intentarlo dentro de unos instantes.';

  @override
  String notice_retryAfter(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Vuelve a intentarlo dentro de $seconds segundos.',
      one: 'Vuelve a intentarlo dentro de $seconds segundo.',
    );
    return '$_temp0';
  }

  @override
  String notice_retryAfterMinutes(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: 'Vuelve a intentarlo dentro de $minutes minutos.',
      one: 'Vuelve a intentarlo dentro de $minutes minuto.',
    );
    return '$_temp0';
  }

  @override
  String notice_retryAfterHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Vuelve a intentarlo dentro de $hours horas.',
      one: 'Vuelve a intentarlo dentro de $hours hora.',
    );
    return '$_temp0';
  }

  @override
  String notice_native_title(String code, String protocol) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'system_vpn_resume_unavailable':
          'Reanudación de VPN del sistema no disponible',
      'system_vpn_resume_corrupt': 'Reanudación de VPN del sistema no válida',
      'system_vpn_resume_session_invalid':
          'Sesión de reanudación de VPN no válida',
      'system_vpn_resume_identity_changed': 'La identidad VPN ha cambiado',
      'system_vpn_resume_identity_invalid':
          'Identidad de reanudación de VPN no válida',
      'system_vpn_resume_storage_failed':
          'Almacenamiento de reanudación de VPN no disponible',
      'system_vpn_resume_network_timeout': 'Reanudación de VPN sin red',
      'system_vpn_resume_blocked': 'Reanudación de VPN bloqueada',
      'system_vpn_resume_failed': 'Reanudación de VPN fallida',
      'system_vpn_resume_error_invalid':
          'Error de reanudación de VPN no válido',
      'wireguard_identity_store_failed': 'Identidad WireGuard no guardada',
      'wireguard_identity_unavailable': 'Identidad WireGuard no disponible',
      'vpn_host_destroyed': 'Host VPN de Android detenido',
      'vpn_host_unavailable': 'Host VPN de Android no disponible',
      'vpn_permission_required': 'Permiso VPN necesario',
      'vpn_permission_denied': 'Permiso VPN rechazado',
      'vpn_permission_other_vpn': 'Hay otra VPN activa',
      'vpn_permission_request_failed': 'No se pudo solicitar el permiso',
      'wireguard_foreground_service_unavailable':
          'Servicio WireGuard no disponible',
      'wireguard_identity_invalid': 'Clave WireGuard local no válida',
      'wireguard_identity_in_use': 'Identidad WireGuard ya utilizada',
      'wireguard_configuration_invalid': 'Configuración WireGuard no válida',
      'wireguard_operation_pending': 'Operación WireGuard todavía activa',
      'wireguard_start_failed': 'Inicio de $protocol rechazado',
      'wireguard_stop_timeout': 'Detención de WireGuard no confirmada',
      'wireguard_handshake_timeout': '$protocol no responde',
      'openvpn_connection_timeout': 'OpenVPN no responde',
      'openvpn_core_unavailable': 'Motor OpenVPN no disponible',
      'openvpn_operation_pending': 'Sesión OpenVPN todavía activa',
      'openvpn_stop_timeout': 'Detención de OpenVPN no confirmada',
      'openvpn_profile_unavailable': 'Falta el perfil OpenVPN local',
      'openvpn_native_failed': 'Llamada nativa OpenVPN interrumpida',
      'openvpn_key_generation_failed':
          'No se pudo crear la clave OpenVPN P-256',
      'openvpn_csr_generation_failed': 'No se pudo crear el CSR OpenVPN',
      'openvpn_identity_store_failed': 'Identidad OpenVPN no guardada',
      'openvpn_identity_clear_failed': 'Eliminación OpenVPN incompleta',
      'openvpn_identity_in_use': 'Identidad OpenVPN todavía utilizada',
      'openvpn_tls_verification_required': 'Falta la verificación TLS OpenVPN',
      'openvpn_cipher_invalid': 'Cifrado OpenVPN no válido',
      'openvpn_profile_rejected': 'Perfil OpenVPN rechazado',
      'openvpn_identity_inconsistent': 'Identidad OpenVPN incoherente',
      'tls_handshake_failed': 'Negociación OpenVPN rechazada',
      'tls_alert_unknown_ca': 'Certificado cliente OpenVPN no reconocido',
      'tls_alert_bad_certificate': 'Certificado cliente OpenVPN rechazado',
      'tls_alert_unsupported_certificate': 'Certificado OpenVPN incompatible',
      'tls_client_certificate_required':
          'Certificado cliente OpenVPN necesario',
      'tls_alert_misc': 'Alerta TLS OpenVPN',
      'tls_signature_algorithm_rejected': 'Firma OpenVPN incompatible',
      'tls_handshake_rejected': 'Negociación TLS OpenVPN rechazada',
      'tls_version_rejected': 'Versión TLS OpenVPN incompatible',
      'tls_certificate_expired': 'Certificado TLS caducado',
      'tls_certificate_revoked': 'Certificado TLS revocado',
      'transport_failed': 'Servidor OpenVPN inaccesible',
      'tun_configuration_rejected': 'No se pudo crear la interfaz OpenVPN',
      'tun_setup_failed': 'Falló la configuración TUN OpenVPN',
      'tun_interface_create_failed': 'Falló la creación de la interfaz OpenVPN',
      'tun_interface_disabled': 'Interfaz OpenVPN desactivada',
      'tun_halted': 'Interfaz OpenVPN interrumpida',
      'tun_already_established': 'Interfaz OpenVPN ya abierta',
      'tun_addresses_missing': 'Falta la dirección OpenVPN',
      'tun_routes_missing': 'Faltan las rutas OpenVPN',
      'tun_dns_missing': 'Falta el DNS OpenVPN',
      'tun_permission_revoked': 'Permiso VPN revocado',
      'tun_establish_returned_null': 'Android rechazó la interfaz VPN',
      'openvpn_service_start_failed': 'Servicio OpenVPN no disponible',
      'openvpn_operation_timeout': 'Llamada OpenVPN caducada',
      'openvpn_start_failed': 'Inicio de OpenVPN rechazado',
      'openvpn_connection_failed': 'Conexión OpenVPN interrumpida',
      'openvpn_core_status_error': 'OpenVPN Core terminó con un error',
      'openvpn_stopped_before_connected': 'OpenVPN se detuvo antes de conectar',
      'openvpn_auth_failed': 'Autenticación OpenVPN rechazada',
      'openvpn_client_setup_failed': 'Falló la preparación del cliente OpenVPN',
      'openvpn_client_halted': 'Cliente OpenVPN interrumpido',
      'openvpn_client_restart': 'Reinicio OpenVPN solicitado',
      'openvpn_inactive_timeout': 'OpenVPN inactivo demasiado tiempo',
      'openvpn_session_expired': 'Sesión OpenVPN caducada',
      'openvpn_credentials_required': 'Autenticación OpenVPN no compatible',
      'openvpn_proxy_failed': 'Falló el transporte intermedio OpenVPN',
      'openvpn_compression_failed': 'Compresión OpenVPN rechazada',
      'openvpn_ntlm_crypto_unavailable': 'Cifrado NTLM OpenVPN no disponible',
      'openvpn_feature_unsupported': 'Función OpenVPN no compatible',
      'network_unavailable': 'Conexión a Internet no disponible',
      'network_lost': 'Red no disponible',
      'certificate_validation_failed': 'Certificado del servidor rechazado',
      'openvpn_certificate_expired': 'Certificado OpenVPN caducado',
      'tunnel_active_for_another_account':
          'El túnel de otra cuenta sigue activo',
      'tunnel_already_active': 'Túnel nativo ya activo',
      'tunnel_stop_timeout': 'Detención de $protocol no confirmada',
      'tunnel_stop_failed': 'Sesión VPN todavía activa',
      'tunnel_disconnected': '$protocol interrumpido',
      'native_bridge_unavailable': 'Puente Android no disponible',
      'native_operation_failed': 'Operación Android interrumpida',
      'invalid_arguments': 'Parámetros VPN incompletos',
      'invalid_account_id': 'Cuenta VPN no válida',
      'invalid_device_id': 'Identificador de dispositivo no válido',
      'storage_key_not_allowed': 'Clave de almacenamiento rechazada',
      'secure_storage_read_failed': 'Lectura segura imposible',
      'secure_storage_write_failed': 'Escritura segura imposible',
      'key_generation_failed': 'No se pudo generar la clave WireGuard',
      'csr_generation_failed': 'No se pudo generar el CSR OpenVPN',
      'openvpn_recovery_exhausted': 'Reconexión de OpenVPN ya utilizada',
      'openvpn_recovery_failed': 'Reconexión de OpenVPN fallida',
      'openvpn_renewal_required': 'Es necesario renovar el certificado OpenVPN',
      'openvpn_renewal_rate_limited': 'Demasiados intentos',
      'stealth_entries_unavailable': 'Stealth no está listo',
      'stealth_engine_unavailable': 'Stealth no disponible',
      'stealth_handshake_timeout': 'Stealth no respondió',
      'cached_profile_unavailable': 'Ninguna conexión guardada',
      'start_requires_app': 'Inicia la conexión desde la aplicación',
      'other': 'Error VPN nativo sin clasificar',
    });
    return '$_temp0';
  }

  @override
  String notice_native_message(String code, String protocol) {
    String _temp0 = intl.Intl.selectLogic(code, {
      'system_vpn_resume_unavailable':
          'Android no encuentra una sesión VPN que se pueda reanudar. Inicie una nueva conexión en la aplicación.',
      'system_vpn_resume_corrupt':
          'Los datos de reanudación de VPN guardados no son válidos y no se usarán. Inicie una nueva conexión.',
      'system_vpn_resume_session_invalid':
          'La sesión guardada ya no permite reanudar la VPN. Vuelva a iniciar sesión en la aplicación.',
      'system_vpn_resume_identity_changed':
          'La identidad VPN local ha cambiado. Se detuvo la reanudación; inicie una nueva conexión.',
      'system_vpn_resume_identity_invalid':
          'La identidad para reanudar no es válida. Inicie una nueva conexión.',
      'system_vpn_resume_storage_failed':
          'Android no pudo leer ni actualizar los datos de reanudación cifrados. Inicie una nueva conexión.',
      'system_vpn_resume_network_timeout':
          'Android no encontró una red a tiempo para reanudar la VPN. Inténtelo de nuevo cuando haya red disponible.',
      'system_vpn_resume_blocked':
          'La reanudación de VPN está bloqueada. Compruebe los ajustes de Android e inicie una nueva conexión.',
      'system_vpn_resume_failed':
          'Falló la reanudación de VPN de Android. Inicie una nueva conexión en la aplicación.',
      'system_vpn_resume_error_invalid':
          'Android devolvió un error de reanudación no utilizable. Inicie una nueva conexión.',
      'wireguard_identity_store_failed':
          'Android no pudo guardar la identidad WireGuard cifrada de esta cuenta.',
      'wireguard_identity_unavailable':
          'No hay una identidad WireGuard utilizable para esta conexión.',
      'vpn_host_destroyed':
          'Se detuvo el componente de Android que alojaba la VPN. Inicie una nueva conexión.',
      'vpn_host_unavailable':
          'Android no puede crear el componente que aloja la VPN. Inténtelo de nuevo tras comprobar los ajustes de VPN.',
      'openvpn_renewal_required':
          'El certificado OpenVPN no se ha podido renovar automáticamente. Inicia una nueva conexión en la aplicación.',
      'openvpn_recovery_failed':
          'La reconexión automática ha fallado. Inicia una nueva conexión en la aplicación.',
      'openvpn_recovery_exhausted':
          'La reconexión automática ya se ha utilizado. Inicia una nueva conexión en la aplicación.',
      'vpn_permission_required':
          'Android necesita una nueva autorización VPN antes de iniciar el túnel.',
      'vpn_permission_denied':
          'Autoriza FuzeVPN en la solicitud de Android para continuar.',
      'vpn_permission_other_vpn':
          'Android no dio a FuzeVPN el permiso VPN porque otra app de VPN está activa. Si está configurada como « VPN siempre activada », desactívalo en los ajustes de VPN de Android y vuelve a intentarlo.',
      'vpn_permission_request_failed':
          'Android no pudo abrir la pantalla de autorización VPN.',
      'wireguard_foreground_service_unavailable':
          'Android no pudo mantener el servicio WireGuard en primer plano.',
      'wireguard_identity_invalid':
          'La clave WireGuard cifrada de esta cuenta no se puede leer o no es válida.',
      'wireguard_identity_in_use':
          'Otra operación todavía utiliza la clave WireGuard de esta cuenta.',
      'wireguard_configuration_invalid':
          'La dirección, el DNS, la clave del servidor o las rutas WireGuard recibidas no son válidas.',
      'wireguard_operation_pending':
          'La operación WireGuard anterior todavía no ha liberado su servicio nativo.',
      'wireguard_start_failed':
          'El motor $protocol rechazó la activación de la configuración.',
      'wireguard_stop_timeout':
          'El servicio WireGuard no confirmó la liberación de la interfaz VPN dentro del plazo.',
      'wireguard_handshake_timeout':
          'El servidor no respondió a tiempo. Prueba con otro protocolo u otra ubicación.',
      'openvpn_connection_timeout':
          'OpenVPN no confirmó a tiempo la conexión con el servidor.',
      'openvpn_core_unavailable':
          'Esta versión de la aplicación no contiene un motor OpenVPN utilizable.',
      'openvpn_operation_pending':
          'El motor nativo conserva la sesión OpenVPN anterior y se niega a crear otra.',
      'openvpn_stop_timeout':
          'OpenVPN Core no confirmó a tiempo la detención y destrucción de su sesión nativa.',
      'openvpn_profile_unavailable':
          'No se puede leer ningún perfil OpenVPN validado para esta conexión.',
      'openvpn_native_failed':
          'Un error de la aplicación interrumpió OpenVPN. Vuelve a conectar. Si el problema persiste, ejecuta un diagnóstico.',
      'openvpn_key_generation_failed':
          'Android Keystore no pudo crear o leer la clave privada P-256 no exportable.',
      'openvpn_csr_generation_failed':
          'La clave de Android Keystore no pudo firmar la solicitud de certificado OpenVPN.',
      'openvpn_identity_store_failed':
          'No se pudo guardar el certificado o perfil OpenVPN en el almacenamiento cifrado.',
      'openvpn_identity_clear_failed':
          'Android no pudo eliminar toda la identidad OpenVPN local de esta cuenta.',
      'openvpn_identity_in_use':
          'Una sesión OpenVPN nativa todavía utiliza la clave o el certificado de este dispositivo.',
      'openvpn_tls_verification_required':
          'El perfil no exige explícitamente verificar el certificado del servidor.',
      'openvpn_cipher_invalid':
          'El servidor proporcionó un algoritmo de cifrado que no está en la lista autorizada.',
      'openvpn_profile_rejected':
          'El perfil recibido del servidor no es compatible. Vuelve a crear este dispositivo e inténtalo de nuevo.',
      'openvpn_identity_inconsistent':
          'El certificado no coincide con la identidad segura de este dispositivo. No se sustituyó ningún perfil local.',
      'tls_handshake_failed':
          'El servidor rechazó la negociación TLS. Vuelve a crear el perfil si el problema persiste.',
      'tls_alert_unknown_ca':
          'El servidor no reconoce la autoridad del certificado de este dispositivo. Hay que comprobar el servidor OpenVPN.',
      'tls_alert_bad_certificate':
          'El servidor rechazó el certificado de este dispositivo. Vuelve a crear el dispositivo antes de reintentarlo.',
      'tls_alert_unsupported_certificate':
          'El servidor no admite el tipo de certificado seguro utilizado por Android.',
      'tls_client_certificate_required':
          'El servidor exige un certificado cliente, pero OpenVPN Core no pudo presentarlo.',
      'tls_alert_misc':
          'El servidor devolvió una alerta TLS ajena a las categorías de certificado y versión.',
      'tls_signature_algorithm_rejected':
          'El servidor rechazó el algoritmo ECDSA P-256 de la clave Android Keystore.',
      'tls_handshake_rejected':
          'El servidor interrumpió la negociación TLS antes de conectar.',
      'tls_version_rejected':
          'El cliente y el servidor no encontraron una versión TLS común.',
      'tls_certificate_expired':
          'El certificado presentado durante la conexión ha caducado.',
      'tls_certificate_revoked':
          'El certificado presentado durante la conexión ha sido revocado.',
      'transport_failed':
          'El servidor OpenVPN no responde en la red actual. Inténtalo de nuevo dentro de unos instantes.',
      'tun_configuration_rejected':
          'Android rechazó la configuración de red solicitada por OpenVPN.',
      'tun_setup_failed':
          'OpenVPN Core rechazó el plan de red antes de crear la interfaz Android.',
      'tun_interface_create_failed':
          'OpenVPN Core no pudo obtener la interfaz TUN del VpnService de Android.',
      'tun_interface_disabled':
          'Android u OpenVPN Core desactivó la interfaz TUN durante la conexión.',
      'tun_halted':
          'OpenVPN Core recibió una solicitud para detener la interfaz TUN.',
      'tun_already_established':
          'OpenVPN solicitó una segunda interfaz en la misma conexión. El túnel se detuvo por seguridad.',
      'tun_addresses_missing':
          'El servidor no proporcionó una dirección utilizable para el túnel.',
      'tun_routes_missing':
          'El servidor no proporcionó rutas utilizables para el túnel.',
      'tun_dns_missing':
          'El servidor no proporcionó un servidor DNS utilizable.',
      'tun_permission_revoked':
          'Android retiró el permiso VPN durante la conexión.',
      'tun_establish_returned_null':
          'Android no creó la interfaz, normalmente porque todavía hay otra VPN activa.',
      'openvpn_service_start_failed':
          'Android no pudo iniciar el servicio OpenVPN en primer plano.',
      'openvpn_operation_timeout':
          'Una llamada JNI a OpenVPN Core superó su duración máxima.',
      'openvpn_start_failed':
          'El servicio Android está listo, pero OpenVPN Core no aceptó iniciar el perfil.',
      'openvpn_connection_failed':
          'Inicia una nueva conexión en la aplicación.',
      'openvpn_core_status_error':
          'El bucle nativo OpenVPN terminó con un error sin un evento terminal más preciso.',
      'openvpn_stopped_before_connected':
          'El bucle nativo OpenVPN se detuvo antes de CONNECTED, sin un error Core explícito.',
      'openvpn_auth_failed':
          'El servidor OpenVPN rechazó la autenticación del perfil.',
      'openvpn_client_setup_failed':
          'OpenVPN Core no pudo inicializar el cliente antes de la conexión de red.',
      'openvpn_client_halted':
          'OpenVPN Core recibió una detención terminal del cliente.',
      'openvpn_client_restart':
          'OpenVPN Core solicitó reiniciar su sesión de transporte.',
      'openvpn_inactive_timeout':
          'OpenVPN Core cerró la sesión tras el tiempo límite de inactividad.',
      'openvpn_session_expired':
          'El servidor indicó que la sesión OpenVPN había caducado.',
      'openvpn_credentials_required':
          'El servidor o un proxy solicita credenciales interactivas que no forman parte de este perfil de certificado.',
      'openvpn_proxy_failed':
          'OpenVPN Core indicó un fallo del proxy o relé configurado.',
      'openvpn_compression_failed':
          'OpenVPN Core rechazó el modo de compresión anunciado por el perfil o servidor.',
      'openvpn_ntlm_crypto_unavailable':
          'El perfil solicita un cifrado NTLM no disponible en esta versión.',
      'openvpn_feature_unsupported':
          'El perfil o servidor solicita una función ausente de este cliente Android.',
      'network_unavailable': 'No hay ninguna red física utilizable.',
      'network_lost': 'El túnel se detuvo después de perder la red.',
      'certificate_validation_failed':
          'No se pudo verificar la identidad del servidor OpenVPN.',
      'openvpn_certificate_expired':
          'El certificado OpenVPN ha caducado. Inicia una nueva conexión en la aplicación para renovarlo.',
      'tunnel_active_for_another_account':
          'Hay que detener el túnel de otra cuenta antes de esta conexión.',
      'tunnel_already_active':
          'Android indica que una sesión VPN anterior todavía utiliza la interfaz.',
      'tunnel_stop_timeout':
          'El motor $protocol no confirmó la liberación de la interfaz VPN dentro del plazo.',
      'tunnel_stop_failed':
          'El túnel anterior debe estar totalmente detenido antes de la nueva conexión.',
      'tunnel_disconnected':
          'El motor nativo indicó que el túnel terminó inesperadamente después de iniciarse.',
      'native_bridge_unavailable':
          'La aplicación no puede acceder al servicio VPN de Android. Ciérrala, vuelve a abrirla e inténtalo de nuevo.',
      'native_operation_failed':
          'Un error de la aplicación interrumpió la operación VPN. Inténtalo de nuevo. Si el problema persiste, ejecuta un diagnóstico.',
      'invalid_arguments':
          'La información necesaria para esta operación VPN está incompleta. Inténtalo de nuevo. Si el problema persiste, ejecuta un diagnóstico.',
      'invalid_account_id':
          'La operación nativa no está asociada a un identificador de cuenta válido.',
      'invalid_device_id':
          'Falta el identificador de dispositivo enviado al motor nativo o no es válido.',
      'storage_key_not_allowed':
          'El puente Android bloqueó una clave ajena a la lista de almacenamiento permitida.',
      'secure_storage_read_failed':
          'Android Keystore no pudo descifrar los datos locales de esta cuenta.',
      'secure_storage_write_failed':
          'Android Keystore no pudo cifrar o guardar los datos locales.',
      'key_generation_failed':
          'Android no pudo crear o leer la clave WireGuard en el almacenamiento seguro.',
      'csr_generation_failed':
          'Android Keystore no pudo crear o firmar el CSR P-256 de OpenVPN.',
      'openvpn_renewal_rate_limited': 'Espera antes de intentarlo de nuevo.',
      'stealth_entries_unavailable':
          'Stealth requiere un perfil de WireGuard activo. Inténtalo de nuevo cuando puedas acceder a FuzeVPN o elige otro protocolo.',
      'stealth_engine_unavailable':
          'Stealth no puede iniciarse en este dispositivo. Elige Automático o WireGuard.',
      'stealth_handshake_timeout':
          'El túnel no respondió a través de Stealth. Inténtalo más tarde o elige otra ubicación.',
      'cached_profile_unavailable':
          'No se puede contactar con FuzeVPN y ninguna conexión guardada corresponde a esta ubicación. Inténtalo más tarde.',
      'start_requires_app':
          'La VPN no se puede iniciar desde los ajustes. Inicia la conexión desde FuzeVPN.',
      'other':
          'Falló una rama nativa no documentada. Envía al soporte el código de diagnóstico mostrado abajo.',
    });
    return '$_temp0';
  }

  @override
  String get notice_permissionRequestInProgress_title =>
      'Solicitud de permiso ya abierta';

  @override
  String get notice_permissionRequestInProgress_message =>
      'La solicitud de permiso VPN de Android ya está abierta. Complétala antes de reintentarlo.';

  @override
  String get notice_permissionRequestInterrupted_title =>
      'Solicitud de permiso VPN interrumpida';

  @override
  String get notice_permissionRequestInterrupted_message =>
      'La pantalla de permiso VPN se cerró antes de que la aplicación recibiera una respuesta.';

  @override
  String get notice_openvpnProofMissing_title =>
      'Conexión OpenVPN no confirmada';

  @override
  String get notice_openvpnProofMissing_message =>
      'No se pudo confirmar la conexión OpenVPN. Se detuvo por seguridad. Inténtalo de nuevo.';

  @override
  String get openvpnCleanup_title => 'Perfil OpenVPN revocado';

  @override
  String get openvpnCleanup_working =>
      'Deteniendo y eliminando el perfil OpenVPN revocado…';

  @override
  String get openvpnCleanup_stopFailed =>
      'No se ha confirmado la detención de OpenVPN. Reinténtelo antes de crear un perfil nuevo.';

  @override
  String get openvpnCleanup_cleanupFailed =>
      'No se pudo eliminar por completo el perfil OpenVPN revocado. Reintente la limpieza.';

  @override
  String get openvpnCleanup_complete =>
      'Se ha eliminado el perfil OpenVPN revocado. Pulse Conectar para crear uno nuevo.';

  @override
  String get network_title => 'Configuración de red';

  @override
  String get network_ipv4Fallback =>
      'IPv6 no está disponible temporalmente. La preparación continúa con IPv4.';

  @override
  String get network_rejectedTitle => 'Configuración de red rechazada';

  @override
  String get network_rejectedMessage =>
      'La configuración del túnel está incompleta o no coincide con las direcciones autorizadas. Reinténtelo desde la aplicación.';

  @override
  String get network_unreadableTitle => 'Configuración local ilegible';

  @override
  String get network_unreadableMessage =>
      'No se puede utilizar la configuración de red OpenVPN guardada. Vuelva a conectarse desde la aplicación para actualizarla.';

  @override
  String get network_ipv4 => 'IPv4';

  @override
  String get network_dualStack => 'IPv4 + IPv6';

  @override
  String get protection_title => 'Protección de red';

  @override
  String get protection_subtitle =>
      'Bloquea el acceso directo a Internet si se interrumpe la VPN.';

  @override
  String get protection_active => 'Protección del sistema activa';

  @override
  String get protection_alwaysOnOnly =>
      'VPN siempre activa; active el bloqueo fuera de la VPN';

  @override
  String get protection_inactive => 'Protección del sistema inactiva';

  @override
  String get protection_unknown => 'Compruebe la protección del sistema';

  @override
  String get protection_openSettings => 'Abrir ajustes de Android';

  @override
  String get protection_dialogTitle => 'Configurar la protección de red';

  @override
  String get protection_dialogMessage =>
      'Android administra la VPN siempre activa y el bloqueo de conexiones fuera de la VPN. Compruebe que FuzeVPN está seleccionada y active el bloqueo en los ajustes del sistema.';

  @override
  String get protection_dialogOpen => 'Abrir ajustes';

  @override
  String get session_systemProtectionNote =>
      'Si Android sigue bloqueando el tráfico fuera de la VPN, abra los ajustes del sistema para comprobar o cambiar esta protección.';

  @override
  String get diagnostics_title => 'Diagnóstico';

  @override
  String get diagnostics_settingsTitle => 'Diagnóstico de la aplicación';

  @override
  String get diagnostics_automaticTitle => 'Enviar errores importantes';

  @override
  String get diagnostics_automaticDescription =>
      'Comparte un pequeño informe técnico cuando ocurra un error importante.';

  @override
  String get diagnostics_privacy =>
      'Los informes enviados se vinculan a la cuenta conectada y se conservan durante 30 días. No contienen historial de navegación, contraseñas ni claves VPN.';

  @override
  String get diagnostics_manualOpen => 'Realizar un diagnóstico';

  @override
  String get diagnostics_localDescription =>
      'Crea un informe del estado de la aplicación y la VPN. Tu conexión no cambiará.';

  @override
  String get diagnostics_sendReport => 'Enviar el informe';

  @override
  String get diagnostics_sendHint =>
      'Deja esta casilla desmarcada para conservar el informe en este dispositivo.';

  @override
  String get diagnostics_signedOut =>
      'Inicia sesión en tu cuenta para enviar un informe.';

  @override
  String get diagnostics_localLifetime =>
      'Guarda este informe en este dispositivo para conservarlo al cerrar la aplicación.';

  @override
  String get diagnostics_run => 'Realizar el diagnóstico';

  @override
  String get diagnostics_rerun => 'Repetir el diagnóstico';

  @override
  String get diagnostics_running => 'Comprobando…';

  @override
  String get diagnostics_sending => 'Enviando el informe…';

  @override
  String get diagnostics_prepared => 'Informe preparado en este dispositivo';

  @override
  String get diagnostics_queued => 'Informe pendiente de envío';

  @override
  String get diagnostics_sent => 'Informe recibido';

  @override
  String get diagnostics_failed =>
      'El envío ha fallado. El informe local sigue disponible.';

  @override
  String get diagnostics_preparationFailed =>
      'No se ha podido preparar el diagnóstico. Inténtalo de nuevo.';

  @override
  String get diagnostics_authenticationRequired =>
      'Vuelve a iniciar sesión para enviar el informe.';

  @override
  String get diagnostics_retry => 'Reintentar el envío';

  @override
  String get diagnostics_export => 'Guardar informe';

  @override
  String get diagnostics_exportFailed =>
      'La exportación ha fallado. Inténtalo de nuevo desde el informe local.';

  @override
  String get diagnostics_preferenceFailed =>
      'No se ha podido guardar este ajuste. Inténtalo de nuevo.';

  @override
  String diagnostics_receipt(Object id) {
    return 'Referencia: $id';
  }

  @override
  String diagnostics_received(Object date) {
    return 'Recibido el $date';
  }

  @override
  String diagnostics_expires(Object date) {
    return 'Conservado hasta el $date';
  }

  @override
  String get diagnostics_duplicate => 'Este informe ya se había recibido.';

  @override
  String get diagnostics_preview => 'Vista previa del informe';

  @override
  String diagnostics_eventCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count eventos técnicos adjuntos',
      one: '1 evento técnico adjunto',
      zero: 'No hay eventos técnicos adjuntos',
    );
    return '$_temp0';
  }

  @override
  String get diagnostics_technical => 'Detalles técnicos';

  @override
  String get diagnostics_empty =>
      'Todavía no se ha preparado ningún diagnóstico.';

  @override
  String diagnostics_checkName(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'tunnel_connection': 'Estado del túnel',
      'handshake': 'Confirmación de conexión',
      'certificate': 'Certificado VPN',
      'kill_switch': 'Protección de Android',
      'connectivity': 'Red disponible',
      'api_reachability': 'Acceso al servicio',
      'secure_storage': 'Almacenamiento seguro',
      'other': 'Comprobación local',
    });
    return '$_temp0';
  }

  @override
  String diagnostics_checkResult(String result) {
    String _temp0 = intl.Intl.selectLogic(result, {
      'passed': 'Comprobado',
      'failed': 'Requiere atención',
      'skipped': 'No probado — sin sondeo activo',
      'unknown': 'Información no disponible',
      'other': 'Información no disponible',
    });
    return '$_temp0';
  }

  @override
  String get auth_welcome => 'Te damos la bienvenida a FuzeVPN';

  @override
  String get connection_changeLocation => 'Cambiar ubicación';

  @override
  String get connection_details => 'Detalles de la conexión';

  @override
  String get locations_searchLabel => 'Buscar una ciudad o un país';

  @override
  String get locations_clearSearch => 'Borrar búsqueda';

  @override
  String get locations_filterAll => 'Todos';

  @override
  String get locations_filterFavorites => 'Favoritos';

  @override
  String get locations_filterP2p => 'P2P';

  @override
  String get locations_p2pBadge => 'P2P permitido';

  @override
  String get locations_noP2p => 'Aún no hay ubicaciones P2P';

  @override
  String get locations_noP2pHint =>
      'El P2P no está permitido en ningún servidor por ahora.';

  @override
  String locations_results(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ubicaciones',
      one: '$count ubicación',
    );
    return '$_temp0';
  }

  @override
  String get locations_noResults => 'No se encontraron ubicaciones';

  @override
  String get locations_noResultsHint => 'Prueba otra ciudad u otro país.';

  @override
  String get locations_noFavorites => 'Tus favoritos, siempre a mano';

  @override
  String get locations_noFavoritesHint =>
      'Toca la estrella de una ubicación para guardarla aquí.';

  @override
  String get locations_showAll => 'Ver todas las ubicaciones';

  @override
  String locations_addFavorite(String name) {
    return 'Añadir $name a favoritos';
  }

  @override
  String locations_removeFavorite(String name) {
    return 'Quitar $name de favoritos';
  }

  @override
  String get locations_favoriteSaveFailed =>
      'No se pudo guardar el favorito. Inténtalo de nuevo.';

  @override
  String get locations_emptyTitle => 'No hay ubicaciones disponibles';

  @override
  String get locations_emptyHint =>
      'Actualiza la lista para volver a intentarlo.';

  @override
  String get devices_manage => 'Gestionar mis dispositivos';

  @override
  String get settings_personalization => 'A tu gusto';

  @override
  String get settings_safety => 'Protección';

  @override
  String get settings_help => '¿Necesitas ayuda?';

  @override
  String get settings_about => 'Acerca de FuzeVPN';

  @override
  String get diagnostics_heading => 'Entiende un problema de conexión';

  @override
  String devices_profileStatus(String status) {
    String _temp0 = intl.Intl.selectLogic(status, {
      'active': 'Disponible',
      'pending': 'En preparación',
      'revoked': 'Retirado',
      'expired': 'Caducado',
      'other': 'Estado no disponible',
    });
    return '$_temp0';
  }

  @override
  String get notice_preferenceSave_title => 'Preferencia no guardada';

  @override
  String get notice_preferenceSave_message =>
      'Tu elección se aplica por ahora, pero no se ha podido guardar. Inténtalo de nuevo para conservarla al cerrar la aplicación.';

  @override
  String get connection_androidDisconnectHint =>
      'Si Android mantiene activa la VPN, desactiva « VPN siempre activada » en los ajustes que se abren.';

  @override
  String get protection_learnMore => 'Entender la protección de Android';

  @override
  String get protection_guideWhy =>
      'Esta protección evita que las aplicaciones usen Internet directamente si se interrumpe la VPN. Se configura en Android.';

  @override
  String get protection_guideAlwaysOnTitle => 'VPN siempre activada';

  @override
  String get protection_guideAlwaysOn =>
      'Android mantiene activo el servicio VPN y puede iniciarlo al reiniciar el teléfono.';

  @override
  String get protection_guideBlockTitle => 'Bloquear conexiones sin VPN';

  @override
  String get protection_guideBlock =>
      'Este ajuste impide que el tráfico pase fuera de la VPN, incluso durante una interrupción de la conexión.';

  @override
  String get protection_guideWarning =>
      'Con este bloqueo activado, no tendrás acceso a Internet hasta que la VPN esté conectada.';

  @override
  String get protection_guideStepsTitle => 'Activar la protección';

  @override
  String get protection_guideStep1 =>
      'Abre los ajustes de VPN de Android con el botón de abajo.';

  @override
  String get protection_guideStep2 =>
      'Abre las opciones con el icono de engranaje junto a FuzeVPN.';

  @override
  String get protection_guideStep3 =>
      'Activa « VPN siempre activada » y después « Bloquear conexiones sin VPN », si aparecen estas opciones.';

  @override
  String get protection_guideManufacturers =>
      'Los nombres varían según el teléfono. Si hace falta, busca « VPN » en Ajustes, normalmente en Redes e Internet.';

  @override
  String get protection_guideDisableTitle => 'Desactivar esta protección';

  @override
  String get protection_guideDisable =>
      'En los mismos ajustes, desactiva « Bloquear conexiones sin VPN » para permitir Internet sin la VPN. Desactiva también « VPN siempre activada » si no quieres que Android la reinicie.';

  @override
  String get protection_guideManual =>
      'Tú eliges estos ajustes en Android. FuzeVPN no los cambia por ti.';

  @override
  String get adBlocker_title => 'Bloqueador de anuncios';

  @override
  String get adBlocker_description =>
      'Bloquea anuncios y rastreadores conocidos en tus conexiones VPN.';

  @override
  String get adBlocker_unavailable =>
      'No disponible temporalmente. Tu elección se conserva.';

  @override
  String get adBlocker_loadFailed =>
      'No se pudo cargar este ajuste. Inténtalo de nuevo.';

  @override
  String get adBlocker_saveFailed =>
      'No se pudo guardar esta elección. Inténtalo de nuevo.';

  @override
  String get smartDns_title => 'SmartDNS';

  @override
  String get smartDns_description =>
      'Mira tus servicios de streaming en un televisor o una consola que no pueden usar una VPN, desde la red de tu casa.';

  @override
  String get smartDns_authorized => 'Dirección autorizada';

  @override
  String get smartDns_noIp => 'Aún no hay ninguna dirección autorizada.';

  @override
  String get smartDns_current => 'Dirección de esta red';

  @override
  String get smartDns_matches => 'Esta red está autorizada.';

  @override
  String get smartDns_allow => 'Autorizar esta dirección';

  @override
  String get smartDns_replace => 'Reemplazar por esta dirección';

  @override
  String get smartDns_homeHint =>
      'Hazlo desde el Wi-Fi de tu casa. Con datos móviles, la dirección sería la de tu operador, no la de tu casa.';

  @override
  String get smartDns_removeConfirm =>
      '¿Eliminar la dirección autorizada? SmartDNS dejará de funcionar en los dispositivos de tu casa.';

  @override
  String get smartDns_vpnOn =>
      'Desconecta la VPN para ver y autorizar la dirección de tu red.';

  @override
  String get smartDns_ipv4Required =>
      'SmartDNS necesita una dirección IPv4 y esta red no proporciona ninguna.';

  @override
  String get smartDns_notPublic =>
      'Esta red no tiene una dirección pública propia, así que no se puede autorizar.';

  @override
  String get smartDns_taken =>
      'Esta dirección ya está autorizada por otra cuenta.';

  @override
  String get smartDns_changeLimited =>
      'Has alcanzado el límite de cambios de dirección. Inténtalo más tarde.';

  @override
  String get smartDns_setup =>
      'Cuando tu dirección esté autorizada, introduce estas direcciones DNS en los ajustes de red de tu televisor, consola o router.';

  @override
  String get smartDns_fallback =>
      'El servidor elegido no está disponible. Por ahora responde otro.';

  @override
  String get smartDns_nodeUnavailable =>
      'Este servidor ya no ofrece SmartDNS. Elige otro.';

  @override
  String get smartDns_services => 'Servicios compatibles';

  @override
  String get locations_changeTitle => '¿Cambiar de ubicación?';

  @override
  String locations_changeActive(String name) {
    return 'La VPN se desconectará e intentará conectarse a $name.';
  }

  @override
  String locations_changeIdle(String name) {
    return 'La VPN intentará conectarse a $name.';
  }

  @override
  String get locations_confirmChange => 'Cambiar y conectar';

  @override
  String get locations_changeBusy =>
      'Hay un cambio en curso. Espera antes de elegir otra ubicación.';

  @override
  String get locations_automaticSelection => 'Selección automática';

  @override
  String get locations_cities => 'Ciudades';

  @override
  String get locations_servers => 'Servidores';

  @override
  String locations_viewCities(String name) {
    return 'Ver ciudades de $name';
  }

  @override
  String locations_viewServers(String name) {
    return 'Ver servidores de $name';
  }

  @override
  String locations_countryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count países',
      one: '$count país',
    );
    return '$_temp0';
  }

  @override
  String locations_cityCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ciudades',
      one: '$count ciudad',
    );
    return '$_temp0';
  }

  @override
  String locations_serverCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count servidores',
      one: '$count servidor',
    );
    return '$_temp0';
  }

  @override
  String get locations_allCountries => 'Todos los países';

  @override
  String get locations_backToCountries => 'Volver a los países';

  @override
  String locations_backToCities(String name) {
    return 'Volver a las ciudades de $name';
  }

  @override
  String locations_chooseCountry(String name) {
    return 'Elegir $name';
  }

  @override
  String locations_chooseCity(String name) {
    return 'Elegir $name';
  }

  @override
  String get locations_noCompatibleServer =>
      'No hay servidores compatibles disponibles.';

  @override
  String get externalLink_failed =>
      'No se puede abrir este enlace. Puedes copiarlo y abrirlo en tu navegador.';

  @override
  String get externalLink_elsewhere =>
      'Abre este enlace en tu teléfono o tu ordenador.';

  @override
  String get externalLink_copy => 'Copiar enlace';

  @override
  String get externalLink_copied => 'Enlace copiado';

  @override
  String get externalLink_copyFailed =>
      'No se puede copiar el enlace. Selecciona la dirección que aparece abajo.';

  @override
  String get externalLink_scan =>
      'O escanea este código con tu teléfono para abrir el enlace.';

  @override
  String get settings_deleteAccount => 'Eliminar mi cuenta';

  @override
  String get settings_deleteAccountDetail =>
      'Consultar cómo solicitar la eliminación de la cuenta';

  @override
  String get billing_title => 'Fuze Premium';

  @override
  String get billing_subtitle => 'Elige tu suscripción VPN.';

  @override
  String get billing_subscribe => 'Suscribirse';

  @override
  String get billing_choosePlan => 'Elige un plan para continuar.';

  @override
  String get billing_monthly => 'Mensual';

  @override
  String get billing_yearly => 'Anual';

  @override
  String get billing_continue => 'Continuar con Google Play';

  @override
  String get billing_restore => 'Restaurar compras';

  @override
  String get billing_manage => 'Gestionar suscripción';

  @override
  String get billing_deleteAccountWarning =>
      'Si tienes una suscripción de Google Play, eliminar tu cuenta de FuzeVPN no cancela su renovación. Gestiona o cancela la renovación por separado en Google Play.';

  @override
  String get billing_deleteAccountContinue =>
      'Continuar a la solicitud de eliminación de la cuenta';

  @override
  String get account_deletionConfirm =>
      '¿Quieres solicitar la eliminación definitiva de tu cuenta y de sus datos? Tu sesión se cerrará cuando se acepte la solicitud.';

  @override
  String get account_deletionFailed =>
      'No se ha confirmado la eliminación de tu cuenta. Vuelve a intentarlo más tarde.';

  @override
  String get account_deletionAccepted =>
      'Se ha aceptado tu solicitud de eliminación de la cuenta.';

  @override
  String get account_deletionProbablyProcessed =>
      'Probablemente tu solicitud de eliminación de la cuenta ya se ha procesado. Se ha cerrado la sesión en este dispositivo.';

  @override
  String get billing_externalDeletionWarning =>
      'Eliminar tu cuenta no cancela tu suscripción. Cancela la renovación por separado a través de tu proveedor.';

  @override
  String get billing_refresh => 'Actualizar acceso';

  @override
  String get billing_loadingPlans => 'Cargando planes…';

  @override
  String get billing_unavailable =>
      'No hay planes disponibles ahora. Inténtalo más tarde.';

  @override
  String get billing_comingSoon => 'Suscripciones disponibles próximamente.';

  @override
  String get billing_priceDisclosure =>
      'Precio proporcionado por Google Play. El importe final y los impuestos aplicables se confirman antes de que confirmes.';

  @override
  String get billing_renewalMonthly =>
      'Se renueva automáticamente cada mes, salvo cancelación. Puedes cancelar en cualquier momento en las suscripciones de Google Play.';

  @override
  String get billing_renewalYearly =>
      'Se renueva automáticamente cada año, salvo cancelación. Puedes cancelar en cualquier momento en las suscripciones de Google Play.';

  @override
  String get billing_iosRenewalMonthly =>
      'Se renueva automáticamente cada mes, salvo que se cancele al menos 24 horas antes de que termine el periodo actual. Puedes cancelar en cualquier momento en las suscripciones del App Store.';

  @override
  String get billing_iosRenewalYearly =>
      'Se renueva automáticamente cada año, salvo que se cancele al menos 24 horas antes de que termine el periodo actual. Puedes cancelar en cualquier momento en las suscripciones del App Store.';

  @override
  String get billing_active => 'Tu acceso Premium está activo';

  @override
  String billing_accessUntil(String date) {
    return 'Acceso hasta el $date.';
  }

  @override
  String get billing_webManaged =>
      'Tu suscripción se gestiona en el sitio web de FuzeVPN.';

  @override
  String get billing_playManaged =>
      'Tu suscripción se gestiona en Google Play.';

  @override
  String get billing_playOnHold =>
      'Tu suscripción de Google Play está suspendida o pendiente de pago. Abre «Gestionar suscripción» para solucionarlo en Google Play.';

  @override
  String get billing_playReceiptUnlinked =>
      'Esta cuenta de Google Play ya tiene una suscripción a Fuze Premium que no está activa para esta cuenta de FuzeVPN. Abre «Gestionar suscripción» para revisarla en Google Play.';

  @override
  String get billing_inactive => 'No hay ninguna suscripción activa.';

  @override
  String get billing_checkingAccess => 'Comprobando tu acceso…';

  @override
  String get billing_restoring => 'Restaurando compras…';

  @override
  String get billing_pending =>
      'El pago está pendiente. Tu acceso se activará tras la confirmación.';

  @override
  String get billing_cancelled =>
      'Compra cancelada. No se ha activado ninguna suscripción nueva.';

  @override
  String get billing_verifying => 'Verificando la compra…';

  @override
  String get billing_success =>
      'Suscripción activada. Tu acceso Premium está listo.';

  @override
  String get billing_restored => 'Tus compras se han restaurado.';

  @override
  String get billing_restoreEmpty =>
      'No hay compras que restaurar en esta cuenta de Google Play.';

  @override
  String get billing_catalogError =>
      'No se pueden cargar los planes. Inténtalo de nuevo.';

  @override
  String get billing_purchaseError =>
      'No se puede iniciar la compra. Inténtalo de nuevo.';

  @override
  String get billing_verificationError =>
      'La verificación de la compra no está disponible temporalmente. Restaura las compras para reintentarlo.';

  @override
  String get billing_testPurchaseRejected =>
      'FuzeVPN no acepta esta compra de prueba y no da acceso a Premium.';

  @override
  String get billing_restoreError =>
      'No se pueden restaurar las compras. Inténtalo de nuevo.';

  @override
  String get billing_managementError =>
      'No se puede abrir la gestión de suscripciones. Inténtalo de nuevo.';

  @override
  String get billing_storeUnavailable =>
      'Google Play no está disponible en este dispositivo.';

  @override
  String get billing_otherStore =>
      'No se pueden comprar suscripciones en este dispositivo. Suscríbete en la app FuzeVPN de un teléfono Android y luego inicia sesión aquí con la misma cuenta.';

  @override
  String get welcome_title => 'Tu VPN, sin complicaciones.';

  @override
  String get welcome_description =>
      'Protege tu conexión. Mantén el control de tu privacidad.';

  @override
  String get welcome_start => 'Empezar';

  @override
  String get welcome_alreadyPurchased => '¿Ya has comprado?';

  @override
  String get welcome_noAccountRequired =>
      'No necesitas crear una cuenta para empezar.';

  @override
  String get guest_accountTitle => 'Cuenta sin vincular';

  @override
  String get guest_accountDescription =>
      'Restaura tus compras con la misma cuenta de Google Play para usar tu suscripción en otro dispositivo.';

  @override
  String get guest_existingSubscriberSignIn =>
      '¿Ya tienes una suscripción? Iniciar sesión';

  @override
  String get guest_claimTitle => 'Lleva FuzeVPN contigo';

  @override
  String get guest_claimDescription =>
      'Crea una cuenta para acceder a tu suscripción en otros dispositivos. Este paso es opcional.';

  @override
  String get guest_skip => 'Más tarde';

  @override
  String get guest_activationTitle => 'Fuze Premium está activo';

  @override
  String get guest_activationDescription =>
      'Tu suscripción está lista. Usa tu VPN y crea una cuenta cuando quieras.';

  @override
  String get guest_useVpn => 'Usar mi VPN';

  @override
  String get guest_loginRequired =>
      'Esta compra ya está vinculada a una cuenta de FuzeVPN. Inicia sesión en esa cuenta para acceder a tu suscripción.';

  @override
  String get guest_signOutWarning =>
      'Puedes recuperar tu suscripción restaurando las compras con la misma cuenta de Google Play.';

  @override
  String get guest_profileUnavailable =>
      'Tu cuenta ya está vinculada. Inicia sesión para ver y gestionar tus datos.';

  @override
  String get billing_acceptance =>
      'Al continuar, aceptas los Términos de uso y la Política de privacidad.';

  @override
  String get guest_verifyEmailReminder =>
      'Confirma tu dirección de correo para proteger tu cuenta. Puedes seguir usando tu VPN.';

  @override
  String get guest_serviceUnavailable =>
      'El servicio no está disponible temporalmente. Vuelve a intentarlo en unos instantes.';

  @override
  String get guest_networkOffline =>
      'Sin conexión a Internet. Comprueba el Wi-Fi o los datos móviles e inténtalo de nuevo.';

  @override
  String get guest_apiUnreachable =>
      'FuzeVPN no responde desde esta red. Inténtalo más tarde o usa otra red.';

  @override
  String get guest_restoreError =>
      'No se han podido restaurar tus compras. Inténtalo de nuevo con la cuenta de Google Play utilizada para la compra.';

  @override
  String get guest_claimSuccess =>
      'Tu cuenta se ha creado. Tu suscripción y tu acceso al VPN se conservan.';

  @override
  String get guest_claimRecovered =>
      'Se recuperó la cuenta que creaste antes. No se aplicaron el correo y la contraseña que acabas de introducir.';

  @override
  String get guest_emailExists =>
      'Esta dirección de correo ya está en uso. Elige otra o inicia sesión en tu cuenta existente. Tu compra sigue disponible a través de Google Play.';

  @override
  String get guest_claimError =>
      'No se ha podido crear tu cuenta. Puedes seguir usando tu VPN e intentarlo más tarde.';

  @override
  String get guest_secureStorageError =>
      'No se ha podido proteger tu sesión en este dispositivo. Vuelve a intentarlo.';

  @override
  String get guest_premiumRequired =>
      'Elige una suscripción para activar tu VPN.';

  @override
  String get welcome_viewPlans => 'Ver planes';

  @override
  String get google_continue => 'Continuar con Google';

  @override
  String get google_or => 'o';

  @override
  String get google_title => 'Tu cuenta FuzeVPN';

  @override
  String get google_settingUp => 'Completa tu cuenta';

  @override
  String get google_country => 'País de residencia';

  @override
  String get google_profileDescription =>
      'Elige tu país y revisa los dos documentos para crear tu cuenta FuzeVPN.';

  @override
  String get google_claimDescription =>
      'Vincula tu cuenta de invitado con Google. Tu suscripción y dispositivo seguirán asociados a esta cuenta.';

  @override
  String get google_linkTitle => 'Vincular Google con FuzeVPN';

  @override
  String get google_linkDescription =>
      'Confirma el acceso a tu cuenta FuzeVPN existente. No se pide tu contraseña de Google.';

  @override
  String get google_password => 'Contraseña de FuzeVPN';

  @override
  String get google_linkAccount => 'Confirmar la vinculación';

  @override
  String get google_requestEmail => 'Recibir un correo de confirmación';

  @override
  String get google_emailInstructions =>
      'Abre el correo de FuzeVPN e introduce el código de confirmación.';

  @override
  String get google_emailCode => 'Código de confirmación del correo';

  @override
  String get google_confirmEmail => 'Confirmar el código';

  @override
  String get google_restart => 'Elegir otra cuenta de Google';

  @override
  String get google_resume => 'Comprobar este intento';

  @override
  String get google_unavailable =>
      'El acceso con Google no está disponible. Puedes usar correo y contraseña.';

  @override
  String get google_expired =>
      'Este intento ha caducado. Cancélalo y vuelve a empezar.';

  @override
  String get google_conflict =>
      'Esta cuenta de Google ya está vinculada a otra cuenta. Tu cuenta y suscripción actuales se conservan.';

  @override
  String get google_error =>
      'El acceso con Google ha fallado. Inténtalo de nuevo; tu acceso actual se conserva.';

  @override
  String get google_uncertain =>
      'No se pudo confirmar el resultado. Comprueba este intento o cancélalo antes de empezar de nuevo.';

  @override
  String get google_cancelFailed =>
      'No se pudo confirmar la cancelación. Intenta cancelar de nuevo antes de salir.';

  @override
  String get google_cancelled => 'Acceso con Google cancelado.';

  @override
  String get google_selecting => 'Elige tu cuenta de Google…';

  @override
  String get google_verifying => 'Verificando tu cuenta…';

  @override
  String get google_emailUnavailable =>
      'No se pudo enviar el correo de confirmación. Inténtalo más tarde.';

  @override
  String get google_emailSent =>
      'Correo de confirmación enviado. Revisa tu bandeja de entrada.';

  @override
  String get google_rateLimited => 'Espera antes de intentarlo de nuevo.';

  @override
  String get google_busy =>
      'Google no está disponible mientras haya otra operación en curso (conexión VPN, cuenta o invitado). Vuelve a intentarlo cuando termine; tu acceso actual se conserva.';

  @override
  String get google_invalidPassword =>
      'La contraseña de FuzeVPN es incorrecta. Tu cuenta actual se conserva.';

  @override
  String get google_invalidCode =>
      'El código de confirmación no es válido o ha caducado.';

  @override
  String get google_accountChanged =>
      'La sesión ha cambiado. Cancela este intento antes de empezar de nuevo.';

  @override
  String get google_invalidResponse =>
      'No se pudo validar la respuesta. Tu acceso actual se conserva.';

  @override
  String get google_invalidRegistration =>
      'Revisa el país y los dos consentimientos.';

  @override
  String get google_consentRequired =>
      'Elige tu país y acepta los dos documentos para continuar.';

  @override
  String get google_challengeRequired =>
      'Se requiere una comprobación de seguridad adicional. Tu acceso actual se conserva.';

  @override
  String get google_challengeUnavailable =>
      'La comprobación de seguridad no está disponible. Inténtalo más tarde.';

  @override
  String get google_intentMismatch =>
      'Un intento anterior de inicio de sesión con Google sigue pendiente. Cancélalo antes de iniciar esta operación.';

  @override
  String get google_challengeBlocked =>
      'La verificación de seguridad requerida no está disponible en esta aplicación. Esta operación no se puede completar en este momento.';

  @override
  String get google_solveChallenge => 'Realizar la verificación de seguridad';

  @override
  String get google_challengeTitle => 'Verificación de seguridad';

  @override
  String get google_challengeReady =>
      'Verificación completada. Ya puedes confirmar la creación de tu cuenta.';

  @override
  String get google_challengeExpired =>
      'La verificación ha caducado. Repítela antes de confirmar.';

  @override
  String get google_challengeCancelled =>
      'Verificación cancelada. Puedes volver a realizarla.';

  @override
  String get google_challengeFailed =>
      'La verificación de seguridad ha fallado. Inténtalo de nuevo.';

  @override
  String get billing_trialTitle => 'Prueba Fuze Premium gratis';

  @override
  String get billing_trialSubtitle => 'Protege tu conexión desde hoy.';

  @override
  String get billing_trialWeeks => '2 semanas de prueba gratuita';

  @override
  String billing_trialDays(String days) {
    return '$days días de prueba gratuita';
  }

  @override
  String get billing_trialStart => 'Iniciar mi prueba gratuita';

  @override
  String billing_trialFirstCharge(String date) {
    return 'Si empiezas hoy, el primer cobro está previsto para el $date.';
  }

  @override
  String get billing_trialTerms =>
      'Se renueva automáticamente al precio indicado. Para evitar un cobro, cancela en Google Play antes de que termine la prueba.';

  @override
  String get billing_iosTrialTerms =>
      'Se renueva automáticamente al precio indicado. Para evitar un cobro, cancela la suscripción en el App Store al menos 24 horas antes de que termine la prueba.';

  @override
  String billing_trialThenMonthly(String price) {
    return 'Después, $price al mes';
  }

  @override
  String billing_trialThenYearly(String price) {
    return 'Después, $price al año';
  }

  @override
  String get billing_choosePeriod => 'Elige tu plan';

  @override
  String get billing_selectionHint => 'Selecciona un plan para continuar.';

  @override
  String get billing_benefitConnection => 'Conexión cifrada';

  @override
  String get billing_benefitPrivacy => 'Privacidad en línea';

  @override
  String get billing_benefitNoAccount => 'Sin registro obligatorio';

  @override
  String get billing_cancellation => 'Cancelación en Google Play';

  @override
  String get billing_premiumTitle => 'Tu conexión, más protegida.';

  @override
  String get billing_premiumSubtitle => 'Protege tu conexión a tu ritmo.';

  @override
  String get billing_priceMonthly => 'al mes';

  @override
  String get billing_priceYearly => 'al año';

  @override
  String get billing_trialToday => 'Hoy no pagas nada';

  @override
  String get billing_trialConfirmation =>
      'Google Play confirma las fechas, el importe final y los impuestos aplicables antes de que confirmes.';

  @override
  String get billing_offerChanged =>
      'Las condiciones de esta oferta han cambiado. Actualiza los planes y vuelve a elegir.';

  @override
  String get status_waitingNetwork => 'Esperando la red';

  @override
  String get status_waitingNetworkDetail =>
      'No hay ninguna red disponible. La VPN comprobará la conexión cuando vuelva la red.';

  @override
  String get locations_favoriteLoadFailed =>
      'No se pudieron cargar los favoritos. Inténtalo de nuevo.';

  @override
  String get locations_favoritesLoading => 'Cargando favoritos…';

  @override
  String get devices_outdated =>
      'Es posible que esta lista no esté actualizada.';

  @override
  String get devices_removed =>
      'Este dispositivo se ha eliminado de tu cuenta. Conecta la VPN para volver a registrarlo.';

  @override
  String get devices_removedVpnOn =>
      'Este dispositivo se ha eliminado de tu cuenta, así que su VPN ya no puede funcionar. Detenla y vuelve a conectarte para registrar el dispositivo de nuevo.';

  @override
  String smartDns_nextChange(Object date) {
    return 'Próximo cambio posible: $date';
  }

  @override
  String get connection_protocolLocked =>
      'Desconecta la VPN para cambiar de protocolo.';

  @override
  String connection_locationUnavailable(Object name) {
    return 'La ubicación $name no está disponible por el momento. Elige otra ubicación o inténtalo más tarde.';
  }

  @override
  String get settings_contactSupport => 'Contactar con soporte';

  @override
  String guest_deviceLimit(Object limit) {
    return 'Esta suscripción ya se usa en $limit dispositivos. Crea tu cuenta para verlos y eliminar uno.';
  }

  @override
  String get guest_removeDeviceWarning =>
      'Sin una cuenta, este dispositivo no podrá volver a registrarse después de eliminarlo. Crea primero tu cuenta para conservar tu acceso VPN.';

  @override
  String get guest_deviceRemoved =>
      'Este dispositivo se ha eliminado de tu suscripción. Crea tu cuenta para volver a registrarlo.';

  @override
  String get notice_tryAgainLater => 'Inténtalo más tarde.';

  @override
  String get billing_purchaseRefused =>
      'Esta cuenta no puede contratar una suscripción por el momento. Inténtalo más tarde.';

  @override
  String get billing_otherPaymentDue =>
      'Hay un pago pendiente de tu suscripción actual. Regularízalo antes de contratar una nueva.';

  @override
  String get guest_purchaseUnclaimed =>
      'Inicia sesión para vincular esta compra a tu cuenta o continúa como invitado.';

  @override
  String get guest_credentialRejected =>
      'Este acceso de invitado ya no está disponible. Inicia sesión o crea una nueva cuenta de invitado.';

  @override
  String get guest_continueAsGuest => 'Continuar como invitado';

  @override
  String get billing_appleAccountMismatch =>
      'Esta compra pertenece a otra cuenta de FuzeVPN. Inicia sesión en esa cuenta o restaura las compras para recuperar una cuenta de invitado.';

  @override
  String get apple_emailRequired =>
      'Apple debe proporcionar una dirección de correo electrónico para crear tu cuenta.';

  @override
  String get account_deletionPassword =>
      'Introduce tu contraseña para confirmar la eliminación de tu cuenta.';

  @override
  String get account_deletionWrongPassword =>
      'Contraseña incorrecta. Tu cuenta no se ha eliminado.';

  @override
  String get account_deletionPaymentPending =>
      'Hay una operación de pago en curso en esta cuenta. Vuelve a intentarlo cuando termine.';

  @override
  String get account_deletionUnavailable =>
      'Todavía no es posible eliminar esta cuenta desde la aplicación. Contacta con soporte para solicitarlo.';
}
