# 🎨 Bambu Spool Scanner

A bash script to read and decode RFID tags from Bambu Lab filament spools using a Proxmark3.

## Features

- 📋 **Full spool data extraction** - Material type, color, weight, temperatures, production date
- 🔄 **Loop mode** - Continuously scan multiple spools
- 🔑 **Automatic key derivation** - Uses Bambu's KDF to generate encryption keys

## Sample Output

```
╔═══════════════════════════════════════════════════════════════╗
║     🎨 BAMBU SPOOL SCANNER                                     ║
╚═══════════════════════════════════════════════════════════════╝

[✓] Connected to Proxmark3 on /dev/cu.usbmodemiceman1
[*] Searching for tag...
[✓] Found Tag UID: 7CA22255
[*] Generating keys (Bambu KDF)...
[✓] Key file: /Users/kt/hf-mf-7CA22255-key.bin
[*] Reading tag data...

╔══════════════════════════════════════════════════════════════╗
║                    BAMBU SPOOL DATA                          ║
╠══════════════════════════════════════════════════════════════╣
║ IDENTIFICATION                                               ║
╟──────────────────────────────────────────────────────────────╢
║  Variant ID:      G00-Y0                                     ║
║  Material ID:     GFG00                                      ║
║  Filament Type:   PETG                                       ║
║  Detailed Type:   PETG Basic                                 ║
╟──────────────────────────────────────────────────────────────╢
║ COLOR                                                        ║
╟──────────────────────────────────────────────────────────────╢
║  Color:           Yellow                                     ║
║  Color Hex:       #FCE300 (RGBA: FCE300FF)                   ║
╟──────────────────────────────────────────────────────────────╢
║ PHYSICAL PROPERTIES                                          ║
╟──────────────────────────────────────────────────────────────╢
║  Spool Weight:    1000g                                      ║
║  Diameter:        1.75mm                                     ║
║  Spool Width:     66.25mm                                    ║
║  Filament Length: 330m                                       ║
╟──────────────────────────────────────────────────────────────╢
║ TEMPERATURE SETTINGS                                         ║
╟──────────────────────────────────────────────────────────────╢
║  Hotend Temp:     220°C - 270°C                              ║
║  Bed Temp:        70°C                                       ║
║  Drying:          65°C for 8h                                ║
╟──────────────────────────────────────────────────────────────╢
║ PRODUCTION INFO                                              ║
╟──────────────────────────────────────────────────────────────╢
║  Produced:        2024-01-23 13:23                           ║
╚══════════════════════════════════════════════════════════════╝
```

## Requirements

- **Proxmark3** - with RRG/Iceman firmware
- **jq** - for JSON parsing (`brew install jq` on macOS)
- **bc** - for math calculations (pre-installed on macOS/Linux)

## Installation

1. Clone this repository:
   ```bash
   git clone https://github.com/yourusername/bambu-spool-scanner.git
   cd bambu-spool-scanner
   ```

2. Make it executable:
   ```bash
   chmod +x read-bambu-spool.sh
   ```

3. (Optional) Set your Proxmark3 client path if not in PATH:
   ```bash
   export PM3_CLIENT="/path/to/your/proxmark3/client/proxmark3"
   ```

## Usage

### Tag Location

The RFID tag is located on the **inside edge** of the spool, under the Bambu logo on the side **without** a space for a filament type sticker. Place this side of the spool on your Proxmark3 antenna.

### Single Scan
Place a Bambu spool on your Proxmark3 and run:
```bash
./read-bambu-spool.sh
```

### Loop Mode
Continuously scan multiple spools (press Ctrl+C to stop):
```bash
./read-bambu-spool.sh -l
```

### Verbose Mode
Show Proxmark3 command output for debugging:
```bash
./read-bambu-spool.sh -v
```


## How It Works

1. **Searches** for a MIFARE Classic 1K tag on the Proxmark3
2. **Generates encryption keys** using Bambu's Key Derivation Function (KDF 4)
3. **Dumps** all 64 blocks from the tag
4. **Decodes** the data according to the [documented block structure](https://github.com/Bambu-Research-Group/RFID-Tag-Guide)

### Data Extracted

| Field | Block | Description |
|-------|-------|-------------|
| Material Type | 2, 4 | Basic and detailed filament type |
| Variant/Material ID | 1 | Bambu's internal product codes |
| Color | 5, 16 | RGBA hex color + multi-color info |
| Spool Weight | 5 | Weight in grams |
| Filament Diameter | 5 | Usually 1.75mm |
| Spool Width | 10 | Physical spool width |
| Filament Length | 14 | Total length in meters |
| Hotend Temps | 6 | Min/max nozzle temperature |
| Bed Temp | 6 | Recommended bed temperature |
| Drying Settings | 6 | Temp and duration |
| Production Date | 12, 13 | Manufacturing timestamp |

## Acknowledgments

- [Bambu-Research-Group/RFID-Tag-Guide](https://github.com/Bambu-Research-Group/RFID-Tag-Guide) - RFID tag documentation
- [Proxmark3 RRG/Iceman](https://github.com/RfidResearchGroup/proxmark3) - proxmark3 tool

## Legal

This tool is for educational and personal use. The RFID tags on Bambu spools contain an RSA-2048 signature that prevents writing modified data that the printer will accept. This tool only **reads** data.

# proxmark-v3-read-bambu-spools
