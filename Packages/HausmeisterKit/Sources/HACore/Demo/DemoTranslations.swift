import Foundation

/// State texts the demo server returns for `frontend/get_translations`.
enum DemoTranslations {
    static func resources(_ language: DemoLanguage) -> [String: String] {
        var result: [String: String] = [:]
        for line in table.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let options = parts[1].split(separator: "|").map(String.init)
            let text = options.indices.contains(language.rawValue) ? options[language.rawValue] : options[0]
            let path = parts[0].split(separator: ".", maxSplits: 2).map(String.init)
            if path.count == 1 {
                result["component.\(path[0]).title"] = text
                result["component.\(path[0]).entity_component._.name"] = text
            } else if path.count == 2 {
                result["component.\(path[0]).entity_component.\(path[1]).name"] = text
            } else if path.count == 3 {
                // `domain.device_class.state` or `domain.@attribute.value`
                if path[1].hasPrefix("@") {
                    result["component.\(path[0]).entity_component._.state_attributes.\(path[1].dropFirst()).state.\(path[2])"] = text
                } else {
                    result["component.\(path[0]).entity_component.\(path[1]).state.\(path[2])"] = text
                }
            }
        }
        for domain in ["light", "switch", "fan", "input_boolean", "automation", "script", "humidifier", "media_player", "binary_sensor", "calendar", "update", "climate", "remote", "siren"] {
            for (state, text) in [("on", ["On", "An", "Allumé"]), ("off", ["Off", "Aus", "Éteint"])] {
                let key = "component.\(domain).entity_component._.state.\(state)"
                if result[key] == nil { result[key] = text[language.rawValue] }
            }
        }
        return result
    }

    private static let table = """
    light=Light|Licht|Lumière
    switch=Switch|Schalter|Interrupteur
    cover=Cover|Abdeckung|Volet
    climate=Climate|Klima|Climat
    fan=Fan|Ventilator|Ventilateur
    humidifier=Humidifier|Luftbefeuchter|Humidificateur
    media_player=Media player|Mediaplayer|Lecteur multimédia
    lock=Lock|Schloss|Serrure
    alarm_control_panel=Alarm control panel|Alarmzentrale|Panneau d'alarme
    camera=Camera|Kamera|Caméra
    binary_sensor=Binary sensor|Binärsensor|Capteur binaire
    sensor=Sensor|Sensor|Capteur
    sensor.temperature=Temperature|Temperatur|Température
    sensor.humidity=Humidity|Luftfeuchtigkeit|Humidité
    vacuum=Vacuum|Staubsauger|Aspirateur
    input_boolean=Toggle|Schalter-Helfer|Entrée booléenne
    input_number=Number helper|Zahlenwert-Helfer|Entrée numérique
    input_select=Dropdown|Auswahl-Helfer|Liste déroulante
    input_button=Button helper|Taster-Helfer|Bouton
    timer=Timer|Timer|Minuteur
    calendar=Calendar|Kalender|Calendrier
    todo=To-do list|To-do-Liste|Liste de tâches
    update=Update|Update|Mise à jour
    weather=Weather|Wetter|Météo
    person=Person|Person|Personne
    zone=Zone|Zone|Zone
    sun=Sun|Sonne|Soleil
    scene=Scene|Szene|Scène
    script=Script|Skript|Script
    automation=Automation|Automation|Automatisation
    demo=Demo|Demo|Démo
    cover._.open=Open|Offen|Ouvert
    cover._.closed=Closed|Geschlossen|Fermé
    cover._.opening=Opening|Öffnet|Ouverture
    cover._.closing=Closing|Schließt|Fermeture
    lock._.locked=Locked|Verriegelt|Verrouillé
    lock._.unlocked=Unlocked|Entriegelt|Déverrouillé
    lock._.locking=Locking|Verriegelt …|Verrouillage
    lock._.unlocking=Unlocking|Entriegelt …|Déverrouillage
    lock._.open=Open|Offen|Ouvert
    climate._.heat=Heat|Heizen|Chauffage
    climate._.cool=Cool|Kühlen|Refroidissement
    climate._.auto=Auto|Automatik|Auto
    climate.@hvac_action.heating=Heating|Heizt|En chauffe
    climate.@hvac_action.cooling=Cooling|Kühlt|Refroidit
    climate.@hvac_action.idle=Idle|Untätig|Inactif
    climate.@hvac_action.off=Off|Aus|Éteint
    climate.@preset_mode.none=None|Keine|Aucun
    climate.@preset_mode.eco=Eco|Eco|Éco
    climate.@preset_mode.comfort=Comfort|Komfort|Confort
    climate.@preset_mode.away=Away|Abwesend|Absent
    climate.@fan_mode.auto=Auto|Automatisch|Auto
    climate.@fan_mode.low=Low|Niedrig|Faible
    climate.@fan_mode.medium=Medium|Mittel|Moyen
    climate.@fan_mode.high=High|Hoch|Élevé
    fan.@preset_mode.auto=Auto|Automatisch|Auto
    fan.@preset_mode.sleep=Sleep|Schlafen|Sommeil
    humidifier.@mode.normal=Normal|Normal|Normal
    humidifier.@mode.eco=Eco|Eco|Éco
    humidifier.@mode.sleep=Sleep|Schlafen|Sommeil
    media_player._.playing=Playing|Wiedergabe|Lecture
    media_player._.paused=Paused|Pausiert|En pause
    media_player._.idle=Idle|Untätig|Inactif
    media_player._.standby=Standby|Standby|Veille
    alarm_control_panel._.disarmed=Disarmed|Unscharf|Désarmée
    alarm_control_panel._.armed_home=Armed home|Scharf (zu Hause)|Armée (présent)
    alarm_control_panel._.armed_away=Armed away|Scharf (abwesend)|Armée (absent)
    alarm_control_panel._.armed_night=Armed night|Scharf (Nacht)|Armée (nuit)
    alarm_control_panel._.arming=Arming|Wird scharf geschaltet|Armement
    camera._.streaming=Streaming|Überträgt|Diffusion
    camera._.idle=Idle|Untätig|Inactif
    vacuum._.docked=Docked|Angedockt|À la base
    vacuum._.cleaning=Cleaning|Reinigt|Nettoyage
    vacuum._.returning=Returning to dock|Kehrt zurück|Retour à la base
    vacuum._.paused=Paused|Pausiert|En pause
    vacuum._.idle=Idle|Untätig|Inactif
    vacuum.@fan_speed.silent=Silent|Leise|Silencieux
    vacuum.@fan_speed.standard=Standard|Standard|Standard
    vacuum.@fan_speed.turbo=Turbo|Turbo|Turbo
    person._.home=Home|Zuhause|À la maison
    person._.not_home=Away|Abwesend|Absent
    timer._.idle=Idle|Bereit|Inactif
    timer._.active=Active|Läuft|Actif
    timer._.paused=Paused|Pausiert|En pause
    sun._.above_horizon=Above horizon|Über dem Horizont|Au-dessus de l'horizon
    sun._.below_horizon=Below horizon|Unter dem Horizont|Sous l'horizon
    update._.on=Update available|Update verfügbar|Mise à jour disponible
    update._.off=Up-to-date|Aktuell|À jour
    binary_sensor.door.on=Open|Geöffnet|Ouvert
    binary_sensor.door.off=Closed|Geschlossen|Fermé
    binary_sensor.window.on=Open|Geöffnet|Ouvert
    binary_sensor.window.off=Closed|Geschlossen|Fermé
    binary_sensor.motion.on=Detected|Erkannt|Détecté
    binary_sensor.motion.off=Clear|Keine|Aucun
    binary_sensor.smoke.on=Detected|Erkannt|Détecté
    binary_sensor.smoke.off=Clear|Kein Rauch|RAS
    binary_sensor.moisture.on=Wet|Nass|Humide
    binary_sensor.moisture.off=Dry|Trocken|Sec
    weather._.sunny=Sunny|Sonnig|Ensoleillé
    weather._.partlycloudy=Partly cloudy|Teilweise bewölkt|Partiellement nuageux
    weather._.cloudy=Cloudy|Bewölkt|Nuageux
    weather._.rainy=Rainy|Regnerisch|Pluvieux
    weather._.clear-night=Clear, night|Klare Nacht|Nuit dégagée
    """
}
