# Package files

Format and content of each file in a package directory. The `.txt` files other than `abstract.txt`, `methods.txt`, and `ethics.txt` are tab-delimited: columns are separated by tabs, and the first line names the columns. Columns listed as required need a value on every line; other columns can be left blank, or left off the end of a line. A package starts as a copy of `package_template/`; [Which files to edit](../README.md#which-files-to-edit) lists which files to fill in, keep, or delete. This README is not used by the script and can be deleted from a package copy.

## package_info.txt

Tab-delimited key/value pairs with no header.

- `title` - the full title of the dataset, everything after the tab. Describe WHAT was measured, WHERE, and WHEN, and write out abbreviations. The ADC requires 7-40 words and recommends 20 or fewer; `eml` stops if the title is outside 7-40 words
- `sensitivity` - one of `non-sensitive`, `de-identified`, `sensitive`

```
title	Willow growth and survival in a common garden at Toolik Field Station, Alaska, 2025
sensitivity	non-sensitive
```

Not used when adding files to a package already on the ADC.

## abstract.txt and methods.txt

Plain text. The abstract summarizes what the data are and why they were collected; the ADC requires at least 100 words, and `eml` stops if it is shorter. The methods describe how the data were collected and processed, including QA/QC through the EVOME dashboard.

## personnel.txt

People for this package, in the EMLassemblyline personnel format. Each person needs one row per role. Required columns: `givenName`, `surName`, `role`. Can be edited in Excel: save with File > Save As > "Tab Delimited Text (.txt)" ("Text (Tab delimited)" on Windows) under the same file name, and delete any blank columns to the right of the table first. A file with accented or other non-English characters (eg é) is edited in a text editor that saves UTF-8 instead.

`creator` and `contact` are the two roles with a set meaning. Any other role is free text describing what the person did:

- `creator` - listed as an author in the data citation, in row order (at least one required)
- `contact` - point of contact for questions about the data (at least one required)
- any other role (eg `field technician`, `lab technician`, `data manager`) - listed under People and Associated Parties with that role, shown on the landing page with its first letter capitalized (eg "Field technician")

The EVOME PIs and co-PIs in `shared/project_personnel.txt` are added automatically, and are listed only under Project Information. A PI or co-PI who is also a creator or contact of this package needs a row here with that role.

`userId` is the person's ORCID ID, eg `0000-0002-1017-9599`; it can be left blank for people without one. The full URL (`https://orcid.org/0000-0002-1017-9599`) is also accepted; anything else stops `template`. Each contact needs an `electronicMailAddress`. `projectTitle`, `fundingAgency`, and `fundingNumber` are only used for PI rows in `shared/project_personnel.txt` (i.e., the file from this directory should not use the roles `PI`, `principalInvestigator`, or `coPrincipalInvestigator`) and can be left blank.

When adding files to a package already on the ADC, creators who are not already listed on the package are added to its citation; contacts are not changed.

```
givenName	middleInitial	surName	organizationName	electronicMailAddress	userId	role	projectTitle	fundingAgency	fundingNumber
Jane	A	Doe	University of Connecticut	jane.doe@uconn.edu	0000-0000-0000-0000	creator			
Sam		River	University of Alaska Fairbanks	sriver@alaska.edu	0000-0000-0000-0001	creator			
Jane	A	Doe	University of Connecticut	jane.doe@uconn.edu	0000-0000-0000-0000	contact			
Alex		Stone	University of Connecticut			field technician			
```

## keywords.txt (optional)

Keywords for this package only, in the same format as `shared/project_keywords.txt`. Required column: `keyword`. Put each keyword on its own line. Keywords are usually 1-2 words; a 3-word keyword gets a warning, and more than 3 words stops `template`. Add one row per keyword; they are combined with the shared keywords when `template` runs, so re-run `template` after editing this file. When adding files to a package already on the ADC, only keywords the package does not already have are added. Can be edited in Excel: save with File > Save As > "Tab Delimited Text (.txt)" ("Text (Tab delimited)" on Windows) under the same file name, and delete any blank columns to the right of the table first. A file with accented or other non-English characters (eg é) is edited in a text editor that saves UTF-8 instead.

```
keyword	keywordThesaurus
willow	
Salix	
common garden	
```

The `krewe` from each datasheet export is also added as a keyword (eg `willow_krewe` becomes "willow krewe").

## ethics.txt (optional)

Not part of `package_template/`. Create it only when `shared/project_ethics.txt` plus the krewe statements would be wrong for this package, eg data collected under a permit that is not in the shared files. When present, it replaces all of the shared statements for this package, so it must include every permit that applies. Plain text, one paragraph.

## tables.txt (optional)

A short description of each cleaned data file. Required column: `file`. The `file` column must match the data file name in `dashboard/` exactly; `template` stops if a row names a file that is not there. Files without a description use their file name as the description, which curators will ask to have replaced; `template` lists them in a warning. Can be edited in Excel: save with File > Save As > "Tab Delimited Text (.txt)" ("Text (Tab delimited)" on Windows) under the same file name, and delete any blank columns to the right of the table first. A file with accented or other non-English characters (eg é) is edited in a text editor that saves UTF-8 instead.

```
file	description
willow_growth_2025_p01.txt	Height, canopy, and survival of willow cuttings measured in the Toolik common garden, 2025
```

## dashboard/

Three exports from the [EVOME dashboard](https://ai.studio/apps/30e7508e-9458-452d-859c-ca6c45c25a6a) for each data file in the package:

- `<base>.txt` - cleaned tab-delimited data. It must have a `site` column with the EVOME site code (eg `CHAN`) for every record
- `<base>_metadata_datasheet.csv` - one row of datasheet-level metadata. Its `license` must be exactly `CC0-1.0` (the dashboard default) or `CC-BY-4.0`, the only licenses the ADC accepts, and must be the same for every file in the package
- `<base>_metadata_variables.csv` - one row per column
