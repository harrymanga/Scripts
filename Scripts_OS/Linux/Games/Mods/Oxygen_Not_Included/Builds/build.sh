#!/usr/bin/env bash
# build.sh - Build genérico para mods de Oxygen Not Included (.NET Framework net48).
#
# Solicita mediante GUI (Zenity / Yad / consola) la ruta del proyecto, el .csproj,
# la carpeta de librerías (lib/) y la configuración. Guarda la configuración en
# .build.conf para reutilizarla en siguientes ejecuciones.
#
# Uso:
#   ./build.sh              # GUI interactiva
#   ./build.sh --cli        # sin GUI, usa .build.conf o pide por consola
#   ./build.sh --config     # solo reconfigura rutas y guarda

set -uo pipefail

# ---------------------------------------------------------------------------
# Constantes y detección de UI
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/.build.conf"

# Detectar qué herramienta GUI usar
detect_ui_tool() {
  if command -v zenity >/dev/null 2>&1; then echo "zenity"; return; fi
  if command -v yad >/dev/null 2>&1; then echo "yad"; return; fi
  echo "console"
}

UI_TOOL="${UI_TOOL:-$(detect_ui_tool)}"
export UI_TOOL

# ---------------------------------------------------------------------------
# Helpers de UI
# ---------------------------------------------------------------------------

ui_info() {
  local title="$1" msg="$2"
  case "$UI_TOOL" in
    zenity) zenity --info --title="$title" --text="$msg" --width=400 2>/dev/null ;;
    yad)    yad --info --title="$title" --text="$msg" --width=400 2>/dev/null ;;
    *)      echo "[INFO] $title: $msg" ;;
  esac
}

ui_error() {
  local title="$1" msg="$2"
  case "$UI_TOOL" in
    zenity) zenity --error --title="$title" --text="$msg" --width=400 2>/dev/null ;;
    yad)    yad --error --title="$title" --text="$msg" --width=400 2>/dev/null ;;
    *)      echo "[ERROR] $title: $msg" ;;
  esac
}

# Pide una ruta de directorio; devuelve la ruta en stdout o vacía si cancela.
ui_ask_dir() {
  local title="$1" label="$2" default="$3"
  local result=""
  case "$UI_TOOL" in
    zenity)
      result=$(zenity --file-selection --directory --title="$title" \
        --filename="$default" 2>/dev/null) || true
      ;;
    yad)
      result=$(yad --file --directory --title="$title" \
        --filename="$default" 2>/dev/null) || true
      ;;
    *)
      read -r -p "$label [$default]: " result
      result="${result:-$default}"
      ;;
  esac
  printf '%s' "$result"
}

# Pide un archivo; devuelve la ruta en stdout o vacía si cancela.
ui_ask_file() {
  local title="$1" label="$2" default="$3" pattern="$4"
  local result=""
  case "$UI_TOOL" in
    zenity)
      local filter=""
      [[ -n "$pattern" ]] && filter="--file-filter=$pattern"
      result=$(zenity --file-selection --title="$title" --filename="$default" $filter 2>/dev/null) || true
      ;;
    yad)
      result=$(yad --file --title="$title" --filename="$default" 2>/dev/null) || true
      ;;
    *)
      read -r -p "$label [$default]: " result
      result="${result:-$default}"
      ;;
  esac
  printf '%s' "$result"
}

# Pide una selección de una lista; devuelve la opción elegida.
ui_ask_list() {
  local title="$1" text="$2"; shift 2
  local result=""
  case "$UI_TOOL" in
    zenity)
      result=$(zenity --list --title="$title" --text="$text" --column="Opción" "$@" 2>/dev/null) || true
      ;;
    yad)
      result=$(yad --list --title="$title" --text="$text" --column="Opción" "$@" 2>/dev/null) || true
      ;;
    *)
      local i=1
      local -a opts=()
      for o in "$@"; do echo "  $i) $o" >&2; opts+=("$o"); i=$((i+1)); done
      read -r -p "Elige [1-$#]: " result
      # Validar que sea numérico y esté en rango antes de indexar el array
      if [[ "$result" =~ ^[0-9]+$ ]] && (( result >= 1 && result <= $# )); then
        result="${opts[$((result-1))]}"
      else
        result=""
      fi
      ;;
  esac
  printf '%s' "$result"
}
ui_ask_text() {
  local result=""
  case "$UI_TOOL" in
    zenity)
      result=$(zenity --entry --title="$title" --text="$label" --entry-text="$default" 2>/dev/null) || true
      ;;
    yad)
      result=$(yad --entry --title="$title" --text="$label" --entry-text="$default" 2>/dev/null) || true
      ;;
    *)
      read -r -p "$label [$default]: " result
      result="${result:-$default}"
      ;;
  esac
  printf '%s' "$result"
}

# Pregunta sí/no; devuelve 0 si sí, 1 si no/cancela.
ui_ask_yesno() {
  local title="$1" text="$2"
  case "$UI_TOOL" in
    zenity)
      zenity --question --title="$title" --text="$text" --width=350 2>/dev/null && return 0 || return 1
      ;;
    yad)
      yad --question --title="$title" --text="$text" --width=350 2>/dev/null && return 0 || return 1
      ;;
    *)
      read -r -p "$text (s/N): " ans
      [[ "${ans,,}" == "s" || "${ans,,}" == "si" ]] && return 0 || return 1
      ;;
  esac
}

# Muestra una barra de progreso pulsando texto; se cierra sola al terminar stdin.
ui_progress() {
  local title="$1"; shift
  case "$UI_TOOL" in
    zenity) zenity --progress --title="$title" --pulsate --auto-close --width=400 "$@" 2>/dev/null ;;
    yad)    yad --progress --title="$title" --pulsate --auto-close --width=400 "$@" 2>/dev/null ;;
    *)      cat ;;
  esac
}

# ---------------------------------------------------------------------------
# Gestión de configuración persistente (.build.conf)
# ---------------------------------------------------------------------------

load_config() {
  PROJECT_DIR=""
  CSPROJ_FILE=""
  LIB_DIR=""
  BUILD_CONFIG="Debug"
  USE_ILREPACK="false"

  if [[ -f "$CONFIG_FILE" ]]; then
    # Parse key=value lines only (never source, avoids arbitrary code execution)
    while IFS='=' read -r key value; do
      case "$key" in
        PROJECT_DIR) PROJECT_DIR="${value//\"/}" ;;
        CSPROJ_FILE) CSPROJ_FILE="${value//\"/}" ;;
        LIB_DIR) LIB_DIR="${value//\"/}" ;;
        BUILD_CONFIG) BUILD_CONFIG="${value//\"/}" ;;
        USE_ILREPACK) USE_ILREPACK="${value//\"/}" ;;
      esac
    done < "$CONFIG_FILE"
  fi
}

save_config() {
  # Escape backslashes, quotes and dollar signs so values round-trip safely
  local esc_project esc_csproj esc_lib esc_config esc_ilrepack
  esc_project="${PROJECT_DIR//\\/\\\\}"
  esc_project="${esc_project//\"/\\\"}"
  esc_csproj="${CSPROJ_FILE//\\/\\\\}"
  esc_csproj="${esc_csproj//\"/\\\"}"
  esc_lib="${LIB_DIR//\\/\\\\}"
  esc_lib="${esc_lib//\"/\\\"}"
  esc_config="${BUILD_CONFIG//\\/\\\\}"
  esc_config="${esc_config//\"/\\\"}"
  esc_ilrepack="${USE_ILREPACK//\\/\\\\}"
  esc_ilrepack="${esc_ilrepack//\"/\\\"}"

  cat > "$CONFIG_FILE" <<EOF
# Configuración generada por build.sh - $(date)
PROJECT_DIR="$esc_project"
CSPROJ_FILE="$esc_csproj"
LIB_DIR="$esc_lib"
BUILD_CONFIG="$esc_config"
USE_ILREPACK="$esc_ilrepack"
EOF
  ui_info "Configuración guardada" "Se guardó en: $CONFIG_FILE"
}

# ---------------------------------------------------------------------------
# Configuración interactiva por GUI
# ---------------------------------------------------------------------------
interactive_configure() {
  local title_base="Mod Manager ONI - Build"

  # 1. Directorio del proyecto
  local proj
  proj=$(ui_ask_dir "$title_base - Paso 1/4: Carpeta del proyecto" \
    "Selecciona la carpeta que contiene el código fuente del mod:" \
    "${PROJECT_DIR:-$SCRIPT_DIR}")
  if [[ -z "$proj" ]]; then ui_error "Cancelado" "No se seleccionó directorio de proyecto."; return 1; fi
  PROJECT_DIR="$proj"

  # 2. Archivo .csproj
  local csproj_default="$PROJECT_DIR/Mod-Manager.csproj"
  [[ -f "$CSPROJ_FILE" ]] && csproj_default="$CSPROJ_FILE"
  local csproj
  csproj=$(ui_ask_file "$title_base - Paso 2/4: Archivo .csproj" \
    "Selecciona el archivo de proyecto .csproj a compilar:" "$csproj_default" "*.csproj")
  if [[ -z "$csproj" ]]; then ui_error "Cancelado" "No se seleccionó archivo .csproj."; return 1; fi
  CSPROJ_FILE="$csproj"

  # 3. Carpeta de librerías (DLLs de ONI/Unity/terceros)
  local lib_default="$PROJECT_DIR/lib"
  [[ -d "$LIB_DIR" ]] && lib_default="$LIB_DIR"
  local lib
  lib=$(ui_ask_dir "$title_base - Paso 3/4: Carpeta de librerías (DLLs)" \
    "Selecciona la carpeta lib/ con las DLLs de ONI/Unity/terceros:" "$lib_default")
  if [[ -z "$lib" ]]; then ui_error "Cancelado" "No se seleccionó carpeta de librerías."; return 1; fi
  LIB_DIR="$lib"

  # 4. Configuración
  local cfg
  cfg=$(ui_ask_list "$title_base - Paso 4/4: Configuración" \
    "Elige la configuración de compilación:" "Debug" "Release")
  if [[ -z "$cfg" ]]; then cfg="Debug"; fi
  BUILD_CONFIG="$cfg"

  # 5. ILRepack
  if ui_ask_yesno "$title_base - ILRepack" "¿Empaquetar dependencias con ILRepack?"; then
    USE_ILREPACK="true"
  else
    USE_ILREPACK="false"
  fi

  save_config
  ui_info "Listo" "Configuración guardada en .build.conf. Ya puedes compilar."
  return 0
}


# ---------------------------------------------------------------------------
# Compilación
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Ajuste de HintPath en el .csproj
# ---------------------------------------------------------------------------
# Reescribe los HintPath de las referencias para que apunten a lib/<dll>.dll
# dentro del directorio del proyecto. Idempotente: si ya apunta a lib/, no toca.
fix_csproj_hintpaths() {
  local csproj="$1" lib_target="$2"
  [[ -f "$csproj" && -d "$lib_target" ]] || return 0

  local tmp current_ref=""
  tmp="$(mktemp)"
  local fixed=0
  local ref_regex='<Reference[[:space:]]+Include="([^"]+)"'
  local endref_regex='</Reference>'
  local hintpath_regex='<HintPath>.*</HintPath>'

  while IFS= read -r line || [[ -n "$line" ]]; do
    # Detectar <Reference Include="Nombre"> y guardar el nombre del ensamblado
    if [[ "$line" =~ $ref_regex ]]; then
      current_ref="${BASH_REMATCH[1]}"
      printf '%s\n' "$line" >> "$tmp"
      continue
    fi

    # Detectar </Reference> y soltar el nombre actual
    if [[ "$line" =~ $endref_regex ]]; then
      current_ref=""
      printf '%s\n' "$line" >> "$tmp"
      continue
    fi

    # Si estamos dentro de un Reference y hay un HintPath, reescribirlo
    if [[ -n "$current_ref" && "$line" =~ $hintpath_regex ]]; then
      local dll="$lib_target/${current_ref}.dll"
      if [[ -f "$dll" ]]; then
        local indent="${line%%[![:space:]]*}"
        printf '%s<HintPath>lib/%s.dll</HintPath>\n' "$indent" "$current_ref" >> "$tmp"
        fixed=$((fixed+1))
        continue
      fi
    fi

    printf '%s\n' "$line" >> "$tmp"
  done < "$csproj"

  mv "$tmp" "$csproj"

  if [[ $fixed -gt 0 ]]; then
    ui_info "HintPaths ajustados" "Se reescribieron $fixed referencia(s) a lib/ en:
$csproj"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Compilación
# ---------------------------------------------------------------------------

do_build() {
  validate_params || return 1

  local csproj_dir
  csproj_dir="$(dirname "$CSPROJ_FILE")"

  if ! command -v dotnet >/dev/null 2>&1; then
    ui_error "Falta dotnet" "No se encontró 'dotnet' en el PATH. Instala el .NET SDK."
    return 1
  fi
  ui_info "Compilando" "Ejecutando dotnet build en:
$CSPROJ_FILE
Configuración: $BUILD_CONFIG"

  # Detectar TargetFramework del .csproj (ej. net48, net471, netstandard2.1)
  local target_framework
  target_framework="$(grep -oP '<TargetFramework>\K[^<]+' "$CSPROJ_FILE" 2>/dev/null || true)"
  target_framework="${target_framework:-net48}"

  # Validar compatibilidad de TargetFramework con las DLLs de referencia
  if [[ "$target_framework" == "net471" || "$target_framework" == "net472" ]]; then
    ui_info "TargetFramework detectado" "$target_framework (puede ser incompatible con DLLs de .NET 4.8)"
    if ui_ask_yesno "Corregir TargetFramework" "¿Actualizar TargetFramework de $target_framework a net48 en:\n$CSPROJ_FILE\n\nRequerido si las DLLs de referencia son .NET 4.8."; then
      sed -i "s#<TargetFramework>${target_framework}</TargetFramework>#<TargetFramework>net48</TargetFramework>#" "$CSPROJ_FILE"
      target_framework="net48"
      ui_info "TargetFramework actualizado" "Se cambió a net48. Vuelve a ejecutar el build."
      return 0
    fi
  fi



  # Sincronizar DLLs de referencia desde LIB_DIR hacia lib/ (el csproj las busca allí).
  # Se excluyen ensamblados de framework que causan conflictos de versión con net48
  # (netstandard 2.1 del juego vs 2.0 del framework, System.Net.Http duplicado).
  local lib_target="$csproj_dir/lib"
  mkdir -p "$lib_target"
  local synced=0
  if [[ -d "$LIB_DIR" ]]; then
    while IFS= read -r -d '' dll; do
      local name
      name="$(basename "$dll")"
      case "$name" in
        netstandard.dll|System.Net.Http.dll) continue ;;
      esac
      cp -u "$dll" "$lib_target/" 2>/dev/null && synced=$((synced+1))
    done < <(find "$LIB_DIR" -maxdepth 1 -name "*.dll" -print0 2>/dev/null)
  fi
  if [[ $synced -gt 0 ]]; then
    ui_info "Referencias sincronizadas" "Se copiaron $synced DLL(s) desde:
$LIB_DIR
hacia:
$lib_target"
  fi
  # Ajustar HintPaths del .csproj para que apunten a lib/
  fix_csproj_hintpaths "$CSPROJ_FILE" "$lib_target"


  local log_dir="$csproj_dir/bin/$BUILD_CONFIG/$target_framework"
  mkdir -p "$log_dir"
  local log_file="$log_dir/build.log"
  # Ejecutar el build capturando salida
  set +e
  (
    cd "$csproj_dir"
    dotnet build "$(basename "$CSPROJ_FILE")" -c "$BUILD_CONFIG" 2>&1
  ) | tee "$log_file" | ui_progress "Compilando..." --text="Compilando $CSPROJ_FILE ..."
  local build_status=${PIPESTATUS[0]}

  if [[ $build_status -eq 0 ]]; then
    local out_dll
    out_dll="$csproj_dir/bin/$BUILD_CONFIG/$target_framework/$(basename "$CSPROJ_FILE" .csproj).dll"
    # El AssemblyName puede diferir del nombre del archivo; buscar la DLL más reciente
    if [[ ! -f "$out_dll" ]]; then
      out_dll=$(find "$csproj_dir/bin/$BUILD_CONFIG/$target_framework" -name "*.dll" -newer "$log_file" 2>/dev/null | head -1)
    fi

    if [[ -n "$out_dll" && -f "$out_dll" ]]; then
      ui_info "Éxito" "Build completado:
$out_dll"
      # Copiar traducciones .po externas junto al .dll
      local out_dir
      out_dir="$(dirname "$out_dll")"
      copy_translations "$out_dir" "$csproj_dir/strings"

    else
      ui_info "Éxito" "Build completado sin errores (no se localizó la DLL de salida automáticamente)."
    fi

    # ILRepack opcional
    if [[ "$USE_ILREPACK" == "true" ]]; then
      do_ilrepack "$csproj_dir" "$out_dll"
    fi

    return 0
  else
    ui_error "Build falló" "Revisa el log: $log_file"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Copiar traducciones .po externas junto al .dll compilado
# ---------------------------------------------------------------------------
# Copia los archivos .po desde strings/ hacia el directorio de salida del build
# para que estén junto al .dll sin compilarse dentro del ensamblado.
# ---------------------------------------------------------------------------
copy_translations() {
  local out_dir="$1"
  local strings_dir="${2:-$csproj_dir/strings}"

  if [[ ! -d "$strings_dir" ]]; then
    return 0
  fi

  local po_files
  po_files=$(find "$strings_dir" -maxdepth 1 -name "*.po" -print 2>/dev/null)
  if [[ -z "$po_files" ]]; then
    return 0
  fi

  local copied=0
  while IFS= read -r po_file; do
    cp -u "$po_file" "$out_dir/" 2>/dev/null && copied=$((copied+1))
  done <<< "$po_files"

  if [[ $copied -gt 0 ]]; then
    ui_info "Traducciones copiadas" "Se copiaron $copied archivo(s) .po a:
$out_dir"
  fi
}
# ---------------------------------------------------------------------------
# Extraer strings traducibles de los archivos .cs
# ---------------------------------------------------------------------------
# Ejecuta extract_strings.sh para regenerar el .pot desde el código fuente.
# Requiere que PROJECT_DIR y CSPROJ_FILE estén configurados.
do_extract_strings() {
  # 1. Preguntar carpeta del proyecto
  local proj
  proj=$(ui_ask_dir "Extraer strings - Paso 1/2: Carpeta del proyecto" \
    "Selecciona la carpeta que contiene el código fuente del mod:" \
    "${PROJECT_DIR:-$SCRIPT_DIR}")
  if [[ -z "$proj" ]]; then
    ui_error "Cancelado" "No se seleccionó directorio de proyecto."
    return 1
  fi
  PROJECT_DIR="$proj"

  # 2. Preguntar archivo .csproj
  local csproj_default="$PROJECT_DIR/Mod-Manager.csproj"
  [[ -f "$CSPROJ_FILE" ]] && csproj_default="$CSPROJ_FILE"
  local csproj
  csproj=$(ui_ask_file "Extraer strings - Paso 2/2: Archivo .csproj" \
    "Selecciona el archivo de proyecto .csproj a procesar:" "$csproj_default" "*.csproj")
  if [[ -z "$csproj" ]]; then
    ui_error "Cancelado" "No se seleccionó archivo .csproj."
    return 1
  fi
  CSPROJ_FILE="$csproj"

  local csproj_dir
  csproj_dir="$(dirname "$CSPROJ_FILE")"

  # Detectar namespace desde el nombre del proyecto (sin extensión .csproj)
  local namespace
  namespace="$(basename "$CSPROJ_FILE" .csproj)"

  local strings_dir="$csproj_dir/strings"
  local pot_file="$strings_dir/${namespace,,}.pot"

  if [[ ! -f "$SCRIPT_DIR/extract_strings.sh" ]]; then
    ui_error "Falta script" "No se encontró extract_strings.sh en:
$SCRIPT_DIR"
    return 1
  fi

  ui_info "Extrayendo strings" "Ejecutando extract_strings.sh para:
$CSPROJ_FILE
Namespace: $namespace"

  bash "$SCRIPT_DIR/extract_strings.sh" "$namespace" "$csproj_dir" "$pot_file"
  local status=$?

  if [[ $status -eq 0 ]]; then
    ui_info "Extracción completa" "Strings extraídos a:
$pot_file"
  else
    ui_error "Extracción falló" "extract_strings.sh salió con código $status"
    return 1
  fi
  return 0
}


validate_params() {
  if [[ -z "$PROJECT_DIR" || -z "$CSPROJ_FILE" || -z "$LIB_DIR" ]]; then
    ui_error "Configuración incompleta" "Faltan rutas. Ejecuta la configuración primero."
    return 1
  fi
  return 0
}

do_ilrepack() {
  local csproj_dir="$1" out_dll="$2"
  if ! command -v ilrepack >/dev/null 2>&1 && ! command -v mono >/dev/null 2>&1; then
    ui_error "ILRepack no disponible" "No se encontró 'ilrepack' ni 'mono'. Se omite el empaquetado."
    return 0
  fi

  local ilrepack_list="$csproj_dir/ILRepack.List"
  if [[ ! -f "$ilrepack_list" ]]; then
    ui_error "ILRepack.List no encontrado" "No existe: $ilrepack_list"
    return 0
  fi

  if ui_ask_yesno "ILRepack" "¿Proceder a empaquetar dependencias en una sola DLL?"; then
    (
      cd "$csproj_dir"
      if command -v ilrepack >/dev/null 2>&1; then
        ilrepack /libpath:"$LIB_DIR" /out:"$out_dll" @"$ilrepack_list"
      else
        mono ilrepack.exe /libpath:"$LIB_DIR" /out:"$out_dll" @"$ilrepack_list"
      fi
    ) 2>&1 | ui_progress "ILRepack..." --text="Empaquetando dependencias..."
    local repack_status=${PIPESTATUS[0]}
    if [[ $repack_status -ne 0 ]]; then
      ui_error "ILRepack falló" "Código de salida: $repack_status"
      return 1
    fi
    ui_info "ILRepack" "Empaquetado finalizado."
  fi
}

main_menu() {
  while true; do
    local choice
    choice=$(ui_ask_list "Mod Manager ONI - Build" "Elige una acción:" \
      "Configurar rutas y guardar" \
      "Extraer strings desde código fuente" \
      "Compilar (usar configuración guardada)" \
      "Reconfigurar y compilar" \
      "Salir")

    case "$choice" in
      "Configurar rutas y guardar")
        load_config
        interactive_configure || continue
        ;;
      "Extraer strings desde código fuente")
        load_config
        do_extract_strings || continue
        ;;
      "Compilar (usar configuración guardada)")
        load_config
        do_build || continue
        ;;
        "Reconfigurar y compilar")
        interactive_configure || continue
        do_build || continue
        ;;
      "Salir"|"")
        exit 0
        ;;
    esac
  done
}


# ---------------------------------------------------------------------------
# Entrada
# ---------------------------------------------------------------------------

main() {
  if [[ "${1:-}" == "--extract" ]]; then
    load_config
    do_extract_strings
    exit $?
  fi
  if [[ "${1:-}" == "--cli" || "${1:-}" == "--config" ]]; then
    if [[ "${1:-}" == "--config" ]]; then
      load_config
      interactive_configure
      exit $?
    fi
    # --cli: si hay .build.conf, compilar directo; si no, consola
    load_config
    if [[ -z "$PROJECT_DIR" || -z "$CSPROJ_FILE" || -z "$LIB_DIR" ]]; then
      echo "No hay configuración guardada. Ejecuta './build.sh' (GUI) o './build.sh --config'."
      exit 1
    fi
    do_build
    exit $?
  fi

  # Modo interactivo por defecto (GUI si está disponible)
  main_menu
}

main "$@"
