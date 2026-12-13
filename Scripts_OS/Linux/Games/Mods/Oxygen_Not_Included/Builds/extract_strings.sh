#!/usr/bin/env bash
# extract_strings.sh - Extrae strings traducibles de los archivos .cs de un mod ONI
# y genera/actualiza el archivo .pot en strings/
#
# Uso: ./extract_strings.sh <namespace> [directorio_fuente] [archivo_salida]
#
# Ejemplo:
#   ./extract_strings.sh BigStorage
#   ./extract_strings.sh ImbaStorage /ruta/al/mod /ruta/salida.pot
#
# Los strings traducibles se definen como:
#   new LocString("texto en ingles", "STRINGS..." + "CLAVE".ToUpper() + ".SUB")
#   [Option("texto en ingles", "descripcion", "categoria", ...)]
#
set -uo pipefail

NAMESPACE="${1:?Falta namespace del proyecto (ej. BigStorage, ImbaStorage)}"
SRC_DIR="${2:-/run/media/handerson/0CD2ACE7D2ACD66C/Carreras/Mods/Oxygen_Not_Included/Crea_Mods/Big_Storage}"
OUT_FILE="${3:-$SRC_DIR/strings/${NAMESPACE,,}.pot}"

mkdir -p "$(dirname "$OUT_FILE")"

# Nombre del proyecto para el encabezado (primera letra mayúscula)
PROJECT_NAME="${NAMESPACE^}"

# Encabezado del .pot
cat > "$OUT_FILE" <<POTHEADER
msgid ""
msgstr ""
"Project-Id-Version: $PROJECT_NAME\n"
"Report-Msgid-Bugs-To: \n"
"POT-Creation-Date: 2026-12-02 00:00+0000\n"
"PO-Revision-Date: YEAR-MO-DA HO:MI+ZONE\n"
"Last-Translator: \n"
"Language-Team: \n"
"Language: \n"
"MIME-Version: 1.0\n"
"Content-Type: text/plain; charset=UTF-8\n"
"Content-Transfer-Encoding: 8bit\n"
"Plural-Forms: nplurals=2; plural=(n != 1);\n"
POTHEADER

# Procesar cada archivo .cs
for file in $(find "$SRC_DIR" -name "*.cs" 2>/dev/null); do

  # Extraer strings de LocString con concatenación C#:
  #   new LocString("msgid", "STRINGS..." + "CLAVE".ToUpper() + ".SUB")
  while IFS= read -r line; do
    # msgid: primera cadena entre comillas después de new LocString(
    msgid=$(echo "$line" | sed -n 's/.*new LocString("\([^"]*\)".*/\1/p')

    # msgctxt: reconstruir de la concatenación:
    #   Parte fija: "STRINGS..." (antes del primer +)
    #   Clase: "CLAVE".ToUpper() → CLAVE en mayúsculas
    #   Sufijo: +".SUB"
    part_fixed=$(echo "$line" | sed -n 's/.*new LocString([^,]*, *"\([^"]*\)".*/\1/p')
    class_name=$(echo "$line" | sed -n 's/.*"\([^"]*\)"\.ToUpper().*/\U\1/p')
    part_suffix=$(echo "$line" | sed -n 's/.*\.ToUpper() *+ *"\([^"]*\)".*/\1/p')

    if [[ -n "$part_fixed" && -n "$class_name" && -n "$part_suffix" ]]; then
      msgctxt="${part_fixed}${class_name}${part_suffix}"
      echo "" >> "$OUT_FILE"
      echo "#. $msgctxt" >> "$OUT_FILE"
      echo "msgctxt \"$msgctxt\"" >> "$OUT_FILE"
      echo "msgid \"$msgid\"" >> "$OUT_FILE"
      echo "msgstr \"\"" >> "$OUT_FILE"
    fi
  done < <(grep 'new LocString(' "$file" 2>/dev/null)

  # Buscar líneas con [Option("texto", "desc", "categoria", ...)]
  while IFS= read -r line; do
    option_text=$(echo "$line" | sed -n 's/.*\[Option("\([^"]*\)".*/\1/p')
    option_desc=$(echo "$line" | sed -n 's/.*\[Option("[^"]*", *"\([^"]*\)".*/\1/p')
    option_cat=$(echo "$line" | sed -n 's/.*\[Option("[^"]*", *"[^"]*", *"\([^"]*\)".*/\1/p')

    # Handle null or missing category -> use "General"
    if [[ -z "$option_cat" || "$option_cat" == "null" ]]; then
      option_cat="General"
    fi

    if [[ -n "$option_text" && -n "$option_cat" ]]; then
      msgctxt="${NAMESPACE}.STRINGS.UI.OPTION.$option_cat.$(echo "$option_text" | tr ' ' '_' | tr '[:lower:]' '[:upper:]')"
      echo "" >> "$OUT_FILE"
      echo "#. $msgctxt" >> "$OUT_FILE"
      echo "msgctxt \"$msgctxt\"" >> "$OUT_FILE"
      echo "msgid \"$option_text\"" >> "$OUT_FILE"
      echo "msgstr \"\"" >> "$OUT_FILE"
      if [[ -n "$option_desc" ]]; then
        msgctxt_desc="${msgctxt}.DESC"
        echo "" >> "$OUT_FILE"
        echo "#. $msgctxt_desc" >> "$OUT_FILE"
        echo "msgctxt \"$msgctxt_desc\"" >> "$OUT_FILE"
        echo "msgid \"$option_desc\"" >> "$OUT_FILE"
        echo "msgstr \"\"" >> "$OUT_FILE"
      fi
    fi
  done < <(grep '\[Option(' "$file" 2>/dev/null)

done

echo "Extraccion completa: $OUT_FILE"
echo "Strings extraidos: $(grep -c '^msgid "' "$OUT_FILE" 2>/dev/null || echo 0)"
