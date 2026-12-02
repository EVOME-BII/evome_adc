# Shared files

Format and content of each file in `shared/`. These files are used by every package; [When to edit shared files](../README.md#when-to-edit-shared-files) lists when each one changes. The `.txt` files other than the ethics files are tab-delimited: columns are separated by tabs, and the first line names the columns. Columns listed as required need a value on every line; other columns can be left blank, or left off the end of a line.

## project_personnel.txt

The EVOME project PIs and co-PIs, in the EMLassemblyline personnel format (see [personnel.txt](../package_template/README.md#personneltxt)). These rows are added to every package's personnel, ahead of the package's own rows, so the project title and funding are the same for every package. Creators and contacts go in each package's `personnel.txt`. Required columns: `givenName`, `surName`, `role`.

- `PI` - the PI on the NSF award; this row sets the project title and funding. Only one row has this role: EMLassemblyline writes each additional `PI` row as a separate related project
- `principalInvestigator` - another PI, listed with the `PI` row under Project Information
- `coPrincipalInvestigator` - a co-PI, listed with the PIs under Project Information (`collaboratingPrincipalInvestigator` is handled the same way)

People in this file are listed only under Project Information. Anyone who is also a creator or contact of a package is added to that package's `personnel.txt` with that role.

```
givenName	middleInitial	surName	organizationName	electronicMailAddress	userId	role	projectTitle	fundingAgency	fundingNumber
Linda	A	Deegan	Woodwell Climate Research Center	ldeegan@woodwellclimate.org	0000-0002-1017-9599	PI	BII: Evolving Meta-Ecosystems in the Arctic	National Science Foundation	2320675
Mark	C	Urban	University of Connecticut	mark.urban@uconn.edu	0000-0003-3962-4091	principalInvestigator	BII: Evolving Meta-Ecosystems in the Arctic	National Science Foundation	2320675
Christopher		Neill	Woodwell Climate Research Center	cneill@woodwellclimate.org	0000-0002-0232-8371	coPrincipalInvestigator	BII: Evolving Meta-Ecosystems in the Arctic	National Science Foundation	2320675
Natalie	T	Boelman	Lamont-Doherty Earth Observatory, Columbia University	nboelman@ldeo.columbia.edu	0000-0003-3716-2372	coPrincipalInvestigator	BII: Evolving Meta-Ecosystems in the Arctic	National Science Foundation	2320675
Jill	L	Wegrzyn	University of Connecticut	jill.wegrzyn@uconn.edu	0000-0001-5923-0888	coPrincipalInvestigator	BII: Evolving Meta-Ecosystems in the Arctic	National Science Foundation	2320675
```

## project_keywords.txt

Keywords added to every package. Keywords for a single package go in that package's `keywords.txt`. Required column: `keyword`; `keywordThesaurus` can be left blank.

```
keyword	keywordThesaurus
EVOME	
Evolving Meta-Ecosystems Institute	
Arctic	
Alaska	
```

## award.txt

NSF award(s) for the project. This is what fills the ADC "Funding" field and what the EVOME portal's Award Number rule matches on. Required columns: `funderName`, `awardNumber`, `title`.

```
funderName	funderIdentifier	awardNumber	title	awardUrl
National Science Foundation	https://doi.org/10.13039/100000001	2320675	BII: Evolving Meta-Ecosystems in the Arctic	https://www.nsf.gov/awardsearch/showAward?AWD_ID=2320675
```

## project_ethics.txt and `ethics_<krewe>.txt`

Text for the ADC's required Ethical Research Practices field. `project_ethics.txt` covers permits and approvals that apply to all of EVOME (land access and stream monitoring). Each `ethics_<krewe>.txt` covers permits for one krewe and is added after `project_ethics.txt` for any package with data from that krewe (the `krewe` field in the datasheet export). A package's own `ethics.txt` replaces all of these.

| file | permits |
|---|---|
| `project_ethics.txt` | AK DNR Land Use Permit LAS 35331; BLM right-of-way AKAK106721039 (gradient); ADF&G Fish Habitat Permit FH25-III-0067 (stream gages and data loggers); NUGG Native allotment permission |
| `ethics_fish_krewe.txt` | ADF&G Aquatic Resource Permits SF2024-144, SF2025-083, SF2026-156; ADF&G propagative permit P-26-024; MBL IACUC 25-25; UAF IACUC 2415673-3 |
| `ethics_bird_krewe.txt` | ADF&G Scientific Permits 25-089 and 26-002; federal bird banding permit 24496; UNR IACUC 24-12-1233; Columbia IACUC AC-AACH5851 |
| `ethics_willow_krewe.txt` | BLM right-of-way AKAK106782607 (willow common garden) |

Statements follow the convention of other ADC datasets: the issuing agency or institution and the permit or protocol number, without approval dates. Permit numbers come from the EVOME shared drive under Field planning > Safety and permits > [Permits](https://drive.google.com/drive/u/0/folders/1kt8PG7oV9Jjkd4w6FJ3j3mDAesk7KyAM). Update these files when permits are renewed or new ones are issued, and add a file for any krewe that gets its own permits (eg `ethics_insect_krewe.txt`).

Example (`project_ethics.txt`):

```
Work was conducted under Alaska Department of Natural Resources Land Use Permit LAS 35331, Bureau of Land Management right-of-way AKAK106721039, and Alaska Department of Fish and Game Fish Habitat Permit FH25-III-0067. ...
```

## sites.txt

The EVOME sites table, in the same format as the dashboard's sites file. Every `site` code in the data must be in this table, and so must any `site_key` values. `latlong` is "latitude, longitude" in decimal degrees. Required columns: `site`, `site_label`, `latlong`; other columns are kept but not used.

```
site_key	site_label	site	region	latlong	river_name	site_priority
23afee40	Toolik River (TOOL)	TOOL	CEBRO	"68.65145, -149.32234"	Toolik River	secondary
e23724e3	Toolik Lake Inlet (TLIN)	TLIN	CEBRO	"68.627229, -149.593435"	Toolik Inlet	secondary
be52aa83	Imnaviat Creek (IMNA)	IMNA	CEBRO	"68.643784, -149.343292"	Imnaviat Creek	secondary
```

## units_map.txt

Adds to or overrides the conversion from dashboard units to EML standard units (see [Units](../README.md#units)). Only needed when the `template` step stops with `no EML unit for: ...`. Required columns: `dashboard_unit`, `eml_unit`.

- `dashboard_unit` - the unit exactly as written in the `units` column of the dashboard's `_metadata_variables.csv` (the same text shown in the error)
- `eml_unit` - the matching name from the EML unit dictionary

```
dashboard_unit	eml_unit
mm/day	millimeterPerDay
```

To find EML unit names in R:

```r
units <- EML::get_unitList()$units
units[grepl('day', units$id, ignore.case=TRUE), c('id', 'unitType')]
```

The file can be edited in a text editor, or in Excel, saved with File > Save As > "Tab Delimited Text (.txt)" ("Text (Tab delimited)" on Windows) under the same file name; this works unless a unit has accented or other non-English characters. Units that are not in the EML dictionary are not supported by this script.
