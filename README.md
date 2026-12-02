# EVOME Arctic Data Center packages

## Background

Data from NSF-funded Arctic research are archived at the [Arctic Data Center](https://arcticdata.io) (ADC). Data are submitted as data packages. A data package is one or more data files plus one metadata record that describes them: title, abstract, people, funding, methods, permits, dates, site locations, and a definition for every column in every file. The metadata record is stored as an EML (Ecological Metadata Language) file, and the package's landing page, map, search results, and data portals are all built from it.

Packages can be submitted through

1) the [ADC web form](https://arcticdata.io/catalog/submit), which writes the EML from what is typed into the form, or
2) by uploading an EML file and the data files directly from R.

ADC curators review each submission, may ask for changes, and assign a DOI when the package is published. Each update to a published package gets a new DOI.

EVOME will archive many packages that share the same project, funding, permits, and sites, and whose columns are already described in the EVOME dashboard. Entering this by hand in the web form for each package would be slow and inconsistent, so the EML is built from files instead.

## Contents

- [Overview](#overview) - what the script does and the order of steps
- [Requirements](#requirements) - R packages and accounts
- [Directory layout](#directory-layout) - where shared files, the package template, and packages live
- [Which files to edit](#which-files-to-edit) - what to fill in, keep, or delete for a new package, for files added to an existing package, and for shared files
- [Shared file formats](shared/README.md) - format and content of each file in `shared/`
- [Package file formats](package_template/README.md) - format and content of each file in a package directory
- [Usage](#usage) - running `template`, `eml`, and `upload`
- [Adding data files to a package on the ADC](#adding-data-files-to-a-package-on-the-adc) - eg a new season added to a published package
- [Checks](#checks) - what stops the script before anything is uploaded
- [Conversions](#conversions) - how dashboard metadata becomes EML: column classes, missing values, units, and locations
- [Packages with more than one data file](#packages-with-more-than-one-data-file)
- [Not covered](#not-covered)
- [References](#references)

---

## Overview

`adc_package.R` builds the EML for one EVOME data package from EVOME dashboard exports and shared project files, and uploads the package to the ADC.

Data files must first be checked and cleaned with the [EVOME Tabular Dataset Validator & Cleaning Dashboard](https://ai.studio/apps/30e7508e-9458-452d-859c-ca6c45c25a6a). Three of the dashboard's exports for each data file are the input to this script: the cleaned data, the datasheet metadata, and the variable metadata.

```
raw data -> EVOME dashboard (QA/QC, metadata) -> adc_package.R (EML) -> Arctic Data Center
```

Each package is processed on its own:

1. Clean each data file in the EVOME dashboard and download its cleaned data, datasheet metadata, and variable metadata.
2. Copy `package_template/` to a new package directory and fill in its files (see [Which files to edit](#which-files-to-edit)).
3. `template` - convert the dashboard exports into EMLassemblyline metadata templates.
4. Define any categorical codes that `template` lists as missing.
5. `eml` - render the templates to EML, add ADC-specific fields, and validate.
6. `upload` to the ADC test server and check the landing page.
7. `upload` to the ADC production server.

Packages are uploaded as private. ADC curators review them before they are published.

---

## Requirements

- R (>= 4.1)
- R packages: `EMLassemblyline`, `EML`, `data.table`, `dataone`, `datapack`
- an ORCID account linked to the ADC (log in at arcticdata.io and test.arcticdata.io)

```r
install.packages(c('remotes', 'EML', 'data.table', 'dataone', 'datapack'))
remotes::install_github('EDIorg/EMLassemblyline')
```

---

## Directory layout

```
evome_adc/
├── adc_package.R
├── shared/                         # used by every package
│   ├── README.md                   # format of each shared file
│   ├── project_personnel.txt
│   ├── project_keywords.txt
│   ├── award.txt
│   ├── project_ethics.txt
│   ├── ethics_bird_krewe.txt
│   ├── ethics_fish_krewe.txt
│   ├── ethics_willow_krewe.txt
│   ├── sites.txt
│   └── units_map.txt
├── package_template/               # copied to start each new package; never run directly
│   ├── README.md                   # format of each package file
│   ├── package_info.txt
│   ├── abstract.txt
│   ├── methods.txt
│   ├── personnel.txt
│   ├── keywords.txt
│   ├── tables.txt
│   └── dashboard/
└── willow_growth/                  # a package made from package_template/
    ├── package_info.txt
    ├── abstract.txt
    ├── methods.txt
    ├── personnel.txt
    ├── keywords.txt
    ├── tables.txt
    ├── dashboard/                  # exports from the EVOME dashboard
    │   ├── willow_growth_2025_p01.txt
    │   ├── willow_growth_2025_p01_metadata_datasheet.csv
    │   └── willow_growth_2025_p01_metadata_variables.csv
    ├── existing/                   # created by `fetch`; only when adding files to a package on the ADC
    ├── templates/                  # created by `template`
    └── eml/                        # created by `eml`
```

Package directories are not tracked by git (see `.gitignore`): their data and EML go to the ADC, not this repository. The package directory name is used for the EML file name (eg `willow_growth_metadata.xml`). All `.txt` input files are tab-delimited with a header row unless noted. The table files a package uses (`personnel.txt`, `keywords.txt`, `tables.txt`, and `templates/catvars_*.txt`) can be edited in Excel, saved with File > Save As > "Tab Delimited Text (.txt)" ("Text (Tab delimited)" on Windows) under the same file name; this works unless a file has accented or other non-English characters (eg é), which Excel does not save as UTF-8, so those files are edited in a text editor that saves UTF-8. Dashboard exports are not opened and saved in Excel, which rewrites dates like `2025-07-12` as `7/12/2025`.

Text in angle brackets (eg `<surName>`) is placeholder text. `template` and `eml` stop and list the file and line if any placeholder text is left in a package or shared file.

---

## Which files to edit

### For each new package

Copy `package_template/` to a new directory named for the package (lowercase, underscores, no spaces):

```bash
cp -r package_template willow_growth
```

The copy can also be made in Finder (select `package_template`, then File > Duplicate) or Windows File Explorer (copy and paste `package_template`), and the copy renamed (eg from `package_template copy` or `package_template - Copy` to `willow_growth`).

Then go through every file in the new directory. The format of each file, with examples, is in **[package_template/README.md](package_template/README.md)**.

| file | required | what to do |
|---|---|---|
| [`package_info.txt`](package_template/README.md#package_infotxt) | yes | replace the placeholder title; set `sensitivity` |
| [`abstract.txt`](package_template/README.md#abstracttxt-and-methodstxt) | yes | replace the placeholder text |
| [`methods.txt`](package_template/README.md#abstracttxt-and-methodstxt) | yes | replace the placeholder text |
| [`personnel.txt`](package_template/README.md#personneltxt) | yes | replace the placeholder rows with this package's creators and contact; add or delete rows as needed |
| [`keywords.txt`](package_template/README.md#keywordstxt-optional) | no | replace the placeholder row with keywords for this package, or delete the file if there are none |
| [`tables.txt`](package_template/README.md#tablestxt-optional) | no, but curators will ask for it | one row per cleaned data file; delete the file only if descriptions will be added later in the ADC web editor |
| [`ethics.txt`](package_template/README.md#ethicstxt-optional) | no; not in the template | create only if the shared and krewe statements don't describe this package (see [ethics.txt](package_template/README.md#ethicstxt-optional)) |
| [`dashboard/`](package_template/README.md#dashboard) | yes | add the cleaned data, datasheet metadata, and variable metadata exports for every data file in the package |

Do not edit `templates/` or `eml/`. They are rebuilt from the files above each time `template` and `eml` run. The one exception is the `definition` column in `templates/catvars_*.txt` (see [1. template](#1-template)).

### For files added to a package already on the ADC

Copy `package_template/` to a new directory as above. Only some files are used (see [Adding data files to a package on the ADC](#adding-data-files-to-a-package-on-the-adc)). The format of each file, with examples, is in **[package_template/README.md](package_template/README.md)**.

| file | required | what to do |
|---|---|---|
| [`personnel.txt`](package_template/README.md#personneltxt) | yes | creators of the new data files and one contact |
| [`tables.txt`](package_template/README.md#tablestxt-optional) | no, but curators will ask for it | one row per new data file |
| [`dashboard/`](package_template/README.md#dashboard) | yes | exports for the new data files only |
| [`keywords.txt`](package_template/README.md#keywordstxt-optional) | no | keywords to add for the new data files (eg a new site); keywords already on the package are kept. Delete the file if there are none to add |
| `package_info.txt`, `abstract.txt`, `methods.txt` | no | delete; the existing package keeps its title, sensitivity, abstract, and methods |

`fetch` adds an `existing/` directory with the package's current EML (see [Adding data files to a package on the ADC](#adding-data-files-to-a-package-on-the-adc)). Do not edit it.

### When to edit shared files

Shared files apply to every package. They only change when something project-wide changes. The format of each file, with examples, is in **[shared/README.md](shared/README.md)**.

| file | edit when |
|---|---|
| [`project_personnel.txt`](shared/README.md#project_personneltxt) | the EVOME PI changes, or a PI's ORCID or affiliation changes |
| [`award.txt`](shared/README.md#awardtxt) | an award is added, or the award title changes |
| [`project_keywords.txt`](shared/README.md#project_keywordstxt) | a keyword should be added to or removed from every package |
| [`project_ethics.txt`](shared/README.md#project_ethicstxt-and-ethics_krewetxt) | a project-wide permit (land use, right-of-way, Fish Habitat Permit) is renewed, replaced, or added |
| [`ethics_<krewe>.txt`](shared/README.md#project_ethicstxt-and-ethics_krewetxt) | a krewe permit or IACUC protocol is renewed, replaced, or added; add a new file for a krewe that gets its own permits; delete a file only if that krewe's permits no longer apply to any package |
| [`sites.txt`](shared/README.md#sitestxt) | a site is added to or changed in the dashboard's sites table; replace the file with the dashboard's current sites table |
| [`units_map.txt`](shared/README.md#units_maptxt) | `template` stops with `no EML unit for: ...`; keep the header row even when there are no other rows |

Permits and IACUC protocols are renewed on their own schedules, and NSF permit reporting is due each March 1. Check the ethics files against the [permits folder](https://drive.google.com/drive/u/0/folders/1kt8PG7oV9Jjkd4w6FJ3j3mDAesk7KyAM) before each round of submissions.

---

## Usage

`adc_package.R` is run once for each step, with the step as the first argument. Every package goes through three steps: `template`, `eml`, and `upload`. An optional fourth step, `fetch`, is run before them only when adding files to a package already on the ADC.

```bash
Rscript adc_package.R <step> <pkg_dir> <shared_dir> [node]
Rscript adc_package.R fetch <pkg_dir> <shared_dir> <package_doi>
```

| step | what it does |
|---|---|
| `fetch` | optional; only for [adding data files to a package on the ADC](#adding-data-files-to-a-package-on-the-adc). Run before `template` |
| `template` | reads the dashboard exports and package files and writes EMLassemblyline templates to `<pkg_dir>/templates/`; lists any categorical codes that still need a definition |
| `eml` | turns the templates into one EML file in `<pkg_dir>/eml/`, adds the award, data sensitivity, and ethics statement, and checks that the EML is valid |
| `upload` | sends the EML and the cleaned data files to the ADC; `node` is `test` (default) or `prod` |

`pkg_dir` is the package directory and `shared_dir` is the `shared/` directory. Commands are run from the `evome_adc/` directory. For a package directory named `willow_growth`, the three steps in order are:

```bash
Rscript adc_package.R template willow_growth shared
Rscript adc_package.R eml willow_growth shared
Rscript adc_package.R upload willow_growth shared test
```

with a final `upload ... prod` once the test upload looks right. Each step is described below.

### Running from R or RStudio

The same steps can be run from the R console or RStudio. Sourcing `adc_package.R` only loads its functions; each step is then run with `adc()`:

```r
source('~/Downloads/evome_adc/adc_package.R')

adc('template', 'willow_growth')
adc('eml', 'willow_growth')
adc('upload', 'willow_growth')               # test server
adc('upload', 'willow_growth', node='prod')  # production
adc('fetch', 'willow_growth', doi='10.18739/A2XXXXXXX')
```

`adc(step, pkg_dir, shared_dir='shared', node='test', doi=NULL)` takes the same values as the command line. `pkg_dir` and `shared_dir` are relative to the directory `adc_package.R` is in, so `adc()` works from any working directory; full paths also work. `shared_dir` is `shared` unless given. When a step stops with a TO DO list, the `adc()` call ends with `` `eml` stopped; fix the TO DO list above `` and R keeps running.

For `upload`, set the token in R in place of `export DATAONE_TOKEN=...` (see [3. upload](#3-upload)):

```r
Sys.setenv(DATAONE_TOKEN = 'token from test.arcticdata.io')
```

Like `export`, this only lasts for the current R session.

### 1. template

```bash
Rscript adc_package.R template willow_growth shared
```

This writes `willow_growth/templates/`:

- `attributes_<base>.txt` for each data file, from the dashboard's variable metadata
- `geographic_coverage.txt`, with one entry for each site in the data, using coordinates in the data where present (see [Locations](#locations))
- `catvars_<base>.txt` for categorical columns, with `site`, `site_key`, and TRUE/FALSE codes already defined
- `personnel.txt` and `keywords.txt`, combined from the shared `project_*` files and the package files, copies of `abstract.txt` and `methods.txt`, and `intellectual_rights.txt` from the datasheet license

If any categorical codes still need a definition, or the title, abstract, or collection dates need fixing, a TO DO list is printed at the end. `eml` stops until everything on it is fixed:

```
[1] "templates written to:"
[1] "/home/user/evome_adc/willow_growth/templates"

================================================================================
TO DO before running `eml`:

  - fill in the `definition` column for these codes:
      willow_growth/templates/catvars_willow_growth_2025_p01.txt, `treatment`: CTRL, WARM
    (site codes and true/false are filled in already)
================================================================================
```

Fill in the `definition` column for those rows. `catvars_*.txt` can be edited in Excel: save with File > Save As > "Tab Delimited Text (.txt)" ("Text (Tab delimited)" on Windows) under the same file name, and delete any blank columns to the right of the table first. A file with accented or other non-English characters (eg é) is edited in a text editor that saves UTF-8 instead.

```
attributeName	code	definition
site	TOOL	Toolik River (TOOL)
survived	FALSE	false
survived	TRUE	true
treatment	CTRL	Control plot, no warming
treatment	WARM	Open-top chamber warming
```

Re-running `template` rebuilds every file in `templates/` from the dashboard exports, shared files, and package files, so changes belong in those files rather than in `templates/`. The exception is the `definition` column of `catvars_*.txt`: `catvars_*.txt` is rebuilt from the current data, and definitions already filled in are kept for codes that are still in the data. Codes new to the data are added with a blank definition, and codes no longer in the data are dropped.

### 2. eml

```bash
Rscript adc_package.R eml willow_growth shared
```

This writes `willow_growth/eml/willow_growth_metadata.xml` and validates it. It first checks the title, abstract, collection dates, and code definitions, and if any need fixing, prints all of them and stops (see [Checks](#checks)). The temporal coverage runs from the earliest `collection_start` to the latest `collection_end` in the datasheet exports. On top of what EMLassemblyline writes, the EML gets the following, in the form the ADC web form writes them, so the package opens in the web form with these fields filled in:

- the NSF award(s) from `award.txt`, in the Funding field
- the data sensitivity category from `package_info.txt`
- the Ethical Research Practices statement from the package's `ethics.txt`, or, if the package has none, `shared/project_ethics.txt` plus the `ethics_<krewe>.txt` for each krewe in the package. `eml` prints which files were used, and lists any krewe in the package that has no `ethics_<krewe>.txt`:

  ```
  [1] "ethics statement from: shared/project_ethics.txt, shared/ethics_willow_krewe.txt"
  [1] "no ethics file for krewe: insect_krewe (no krewe-specific permits added; create ethics_insect_krewe.txt in shared/ if there are any)"
  ```
- the license (CC0 or CC-BY, from the datasheet exports) as the Usage Rights text
- the PI role as `principalInvestigator`, and the other PIs and co-PIs from `shared/project_personnel.txt` listed with the PI as project personnel (under Project Information on the landing page, not with the package's people)

A valid file prints `TRUE` from the validator, then:

```
[1] "wrote:"
[1] "/home/user/evome_adc/willow_growth/eml/willow_growth_metadata.xml"
```

### 3. upload

`upload` needs an authentication token from the server being uploaded to. The test and production servers issue separate tokens, and a token from one is rejected by the other:

| Upload to | Log in at | Token is checked by |
|---|---|---|
| `test` | [test.arcticdata.io](https://test.arcticdata.io) | `https://cn-stage.test.dataone.org/cn/v2/diag/subject` |
| `prod` | [arcticdata.io](https://arcticdata.io) | `https://cn.dataone.org/cn/v2/diag/subject` |

To get a token, log in at the site for that server (check the address bar for `test.` when getting a test token), then go to My profile > Settings > Authentication Token. The page shows the token inside an R command, eg `options(dataone_test_token = "eyJ...")`; copy only the text inside the quotes, which starts with `eyJ`. Tokens expire about 18 hours after they are issued, so get a new one each session. Keep tokens out of scripts and repositories.

`DATAONE_TOKEN` only lasts for the terminal window it was set in (or, set with `Sys.setenv()`, the R session). To check which server a token is from:

```bash
echo "== test server:"; curl -s -H "Authorization: Bearer $DATAONE_TOKEN" https://cn-stage.test.dataone.org/cn/v2/diag/subject | head -c 400; echo
echo "== production server:"; curl -s -H "Authorization: Bearer $DATAONE_TOKEN" https://cn.dataone.org/cn/v2/diag/subject | head -c 400; echo
```

The server the token is from returns the account's ORCID; the other returns `InvalidToken`. Uploading with a token from the wrong server stops with:

```
Error creating urn:uuid:...: Session is required for MultipartRequestResolver to resolve the multiParts.
```

Nothing is uploaded when this happens. Get a token from the right server and run `upload` again.

Upload to the test server first:

```bash
export DATAONE_TOKEN="token from test.arcticdata.io"
Rscript adc_package.R upload willow_growth shared test
```

Log in at test.arcticdata.io, open the package from My data sets, and check the landing page: title, people, map, file descriptions, and funding. When it looks right, upload to production:

```bash
export DATAONE_TOKEN="token from arcticdata.io"
Rscript adc_package.R upload willow_growth shared prod
```

`upload` first writes `willow_growth/eml/willow_growth_metadata_upload.xml`, a copy of the EML with the identifiers ADC curators set on every package: the EML's `packageId` is its own identifier, and each data table's `id` is the identifier of its data file, with a download URL. This copy is what is uploaded.

The package is uploaded as private, with edit access for the ADC curation team (`arctic-data-admins`). Curators will contact the submitter by email if anything needs changes before publication.

The ADC web form cannot import an EML file, so packages built here are uploaded with `upload` rather than through the website. Once uploaded, a package can be opened and edited in the web form like any other.

---

## Adding data files to a package on the ADC

Data files can be added to a package that is already on the ADC, eg a new season of data added to a published package. A local directory that was used to create the ADC package is not needed. The optional `fetch` step downloads the package's current EML from the ADC, and `eml` then adds to it:

- a data table entry for each new file
- the dates of the new files, by widening the package's date range
- locations for any new sites or coordinates; a site already in the package has its bounding box widened to include the new data
- keywords from `shared/project_keywords.txt`, the package's `keywords.txt`, and the new files' krewes that aren't already in the package; existing keywords are kept
- creators from `personnel.txt` who aren't already listed (matched on ORCID, then name), added after the existing creators

Everything else in the existing EML (title, abstract, methods, people, funding, ethics statement) is kept as is. Edit those in the ADC web form after the upload if they need to change, eg to update the title's years or to add permits for a krewe that was not in the package before.

1. Copy `package_template/` to a new directory and set it up as in [For files added to a package already on the ADC](#for-files-added-to-a-package-already-on-the-adc).

2. Set a production token, from arcticdata.io (see [3. upload](#3-upload)). It is needed to read the package if it is still private, and for the upload:

   ```bash
   export DATAONE_TOKEN="token from arcticdata.io"
   ```

3. Run `fetch` with the package's DOI, copied from its landing page, eg `10.18739/A2XXXXXXX` (`doi:10.18739/...` and `https://doi.org/10.18739/...` also work). This downloads the package's current EML to `willow_growth_2026/existing/`. Use the DOI of the newest version; `fetch` stops if a newer version exists.

   ```bash
   Rscript adc_package.R fetch willow_growth_2026 shared 10.18739/A2XXXXXXX
   ```

4. Run `template`, `eml`, and `upload` as for a new package, except that `upload` goes straight to `prod`. The package only exists on the production server, so there is no test upload.

   ```bash
   Rscript adc_package.R template willow_growth_2026 shared
   Rscript adc_package.R eml willow_growth_2026 shared
   Rscript adc_package.R upload willow_growth_2026 shared prod
   ```

   Because `existing/` is present, `eml` adds the new files to the downloaded EML instead of building a new one, and `upload` sends it as a new version of the existing package. Each step prints which of the two it is doing (`adding files to the package on the ADC: doi:...` or `building a new package: ...`). If the package changes on the ADC between `fetch` and `upload`, `upload` stops; run `fetch` again with the newest DOI, then `eml`.

5. Check the new version's landing page and email support@arcticdata.io so curators can review it.

The upload replaces the package's EML and adds the new files as a new version of the same package. Files already in the package are kept. New file names must not match file names already in the package.

---

## Checks

The script stops with a message, before anything is uploaded, if:

| check | step | why |
|---|---|---|
| a package, shared, or dashboard file is not UTF-8 | `template`, `eml`, `upload` | accented and other non-English characters can only be read as UTF-8; the file and lines are listed, with how to save it |
| placeholder text (`<...>`) is left in a package or shared file | `template`, `eml` | placeholders would end up in the published record |
| a tab-delimited input file is missing a required column, a line is missing a required value, a line has more columns than the header, an `electronicMailAddress` is not an email address, or a `userId` is not an ORCID ID | `template`, `eml` | usually spaces typed in place of a tab, which puts values in the wrong columns; each line is listed and shown column by column as it was read |
| a data file name has characters other than letters, numbers, hyphens, and underscores | `template`, `eml`, `upload` | ADC file naming guidelines |
| a contact has no email, there is no creator or contact, or a `userId` is not an ORCID ID | `template` | the ADC web form requires a creator and a contact with an email; ORCIDs in any other form are dropped |
| the `license` in the datasheet exports is not exactly `CC0-1.0` or `CC-BY-4.0`, or differs between files in a package | `template`, `eml` | the ADC accepts only CC0 1.0 and CC-BY 4.0 |
| `collection_start` or `collection_end` is blank or not an ISO 8601 date (`YYYY-MM-DD`, optionally with a time and time zone) | `eml` | dates for the package's temporal coverage |
| a data file is not `.txt`, `.tsv`, or `.csv`, or a datasheet export's name does not match its `registered_filename` | `template`, `eml`, `upload` | exports must come from the dashboard as downloaded |
| `latlong` in `sites.txt` is not "latitude, longitude" for a site | `template`, `eml` | site points on the map |
| `tables.txt` lists a file that is not in `dashboard/` | `template`, `eml`, `upload` | usually a typo in the file name, which would leave that file without its description |
| a data file has no `site` column, or a record's `site` is blank, `NA`, or not in `sites.txt` | `template` | every record needs a site, and site codes are the package's locations |
| a keyword in `keywords.txt` or `shared/project_keywords.txt` is more than 3 words | `template`, `eml` | usually several keywords typed on one line; a keyword of 3 words in `keywords.txt` gets a warning only |
| a numeric column's unit has no EML unit | `template` | see [Units](#units) |
| a categorical code has no definition | `eml` | see [1. template](#1-template) |
| the title is not 7-40 words, the abstract is under 100 words, or `sensitivity` is missing (new packages only) | `eml` | ADC quality checks require a 7-40 word title and an abstract of at least 100 words |
| the EML is not valid | `eml`, `upload` | |

Problems with the title, abstract, sensitivity, collection dates, and code definitions are collected and printed together as a TO DO list, so they can all be fixed before running `eml` again. `template` prints the same list at the end:

```
================================================================================
`eml` STOPPED. TO DO, then run `eml` again:

  - the title has 5 words; the ADC requires 7-40 (soil_extracts/package_info.txt)
  - collection_start is blank for soil_extracts_2025_p01.txt (fill it in the dashboard, or in soil_extracts/dashboard/soil_extracts_2025_p01_metadata_datasheet.csv)

  - fill in the `definition` column for these codes:
      soil_extracts/templates/catvars_soil_extracts_2025_p01.txt, `zone`: riparian, upland
    (site codes and true/false are filled in already)
================================================================================
```

`template` also prints a warning for column descriptions shorter than 4 words, which the ADC quality checks flag. Lengthen these in the dashboard and download the variable metadata again.

---

## Conversions

Column classes, units, and definitions come from each data file's `_metadata_variables.csv` export from the dashboard. Missing values and empty cells are read from the cleaned data file itself.

### Column classes

The `inferred_type` column of `_metadata_variables.csv` sets each column's EML class:

| `inferred_type` | EML class |
|---|---|
| `integer`, `float` | numeric |
| `date` | Date (`YYYY-MM-DD`) |
| `datetime` | Date (`YYYY-MM-DDThh:mm:ssZ`) |
| `categorical`, `boolean` | categorical |
| `string`, `key_id`, `key_label` | character |

`site` and `site_key` columns are always treated as categorical, so each code gets a definition from `sites.txt`.

Column definitions come from the `description` column of `_metadata_variables.csv`, or from `data_type_long_name` if the description is blank.

Example, from `willow_growth_2025_p01_metadata_variables.csv`:

```
data_type_long_name,short_name,description,units,quantitative,scale,binary,inferred_type,missing_percent
Canopy height,canopy_height_m,Height of tallest stem from soil surface,meters,TRUE,ratio,FALSE,float,2.5%
```

becomes, in `attributes_willow_growth_2025_p01.txt`:

```
attributeName	attributeDefinition	class	unit	dateTimeFormatString	missingValueCode	missingValueCodeExplanation
canopy_height_m	Height of tallest stem from soil surface	numeric	meter		NA	Value expected but could not be recorded; the reason, if documented, is in the comment column
```

### Missing values and empty cells

The EVOME data standards separate two cases:

- `NA` - a value was expected but could not be recorded. If the reason is documentable (eg below detection limit, sensor fault), it is recorded in the comment column.
- empty cell - the field does not correspond to the observation.

In the EML:

- every column declares `NA` as its missing value code, with the explanation "Value expected but could not be recorded; the reason, if documented, is in the comment column". Under the EVOME standard, `NA` has this meaning in any column, and the ADC quality checks expect a missing value code for every column.
- a column whose cleaned data contain empty cells has "Empty cells indicate the field does not apply to the observation." added to the end of its definition. EML missing value codes cannot be empty, so empty cells are described in the definition instead.

Numeric sentinel values (eg `-9999`) are not allowed by the EVOME data standards and are not declared.

### Units

Units are only used for numeric columns. The `units` column of `_metadata_variables.csv` is converted to an EML standard unit:

| `units` | EML |
|---|---|
| `°C`, `°F` | `celsius`, `fahrenheit` |
| `%` | `percent` |
| `meters`, `centimeters`, `millimeters` | `meter`, `centimeter`, `millimeter` |
| `m²`, `cm²`, `hectares` | `squareMeter`, `squareCentimeters`, `hectare` |
| `grams`, `kg`, `mg` | `gram`, `kilogram`, `milligram` |
| `kPa` | `kilopascal` |
| `decimal degrees N`, `decimal degrees E` | `degree` |
| `pH scale`, `unitless` | `dimensionless` |

A numeric column with any other unit stops the `template` step:

```
Error: no EML unit for: mm/day (in willow_growth_2025_p01.txt); add to shared/units_map.txt
```

To fix this, add a row to `shared/units_map.txt` that pairs the unit with its EML name. [units_map.txt](shared/README.md#units_maptxt) has the format and an R command for looking up EML unit names.

### Locations

Each site in the data becomes one location on the package map, described as `<site_label>, Alaska, USA`. Sites are taken from the `site` column, which every data file must have, with a site code from `sites.txt` on every record.

Where records have their own coordinates (eg the GPS location of each sampled plant), those are used instead of the site's coordinates in `sites.txt`:

- latitude and longitude columns are the columns whose `units` in `_metadata_variables.csv` are `decimal degrees N` and `decimal degrees E`, or else columns named `lat`/`latitude`/`decimal_latitude` and `lon`/`long`/`longitude`/`decimal_longitude`
- a site whose records have coordinates gets a bounding box around those coordinates
- a site whose records have no coordinates gets the single point from `sites.txt`
A data file without a `site` column, or with a blank or `NA` site, stops the `template` step. So do site codes that are not in `sites.txt`:

```
Error: site codes not in sites.txt (willow_growth_2025_p01.txt): TOOK
```

---

## Packages with more than one data file

A package can hold more than one data file, such as one file per season. Put the dashboard exports for all of them in `dashboard/` and add a row for each file to `tables.txt`. All files in a package must have the same license.

Files for a package that is already on the ADC are added with [Adding data files to a package on the ADC](#adding-data-files-to-a-package-on-the-adc).

---

## Not covered

- Replacing or removing data files in a package already on the ADC. Do this in the ADC web form.
- `instrument`, `crs`, `calibration_date`, `sha256`, and `supercedes` from the datasheet exports are not written to the EML.
- Taxonomic coverage. Add it in the ADC web editor after upload, or ask curators to add it.
- Sampling study extent and sampling description (Methods section of the ADC web form). These are optional in the ADC quality checks; add them in the web form after upload if needed.

---

## References

- ADC submission guidelines: https://arcticdata.io/submit/
- EMLassemblyline: https://ediorg.github.io/EMLassemblyline/
- NCEAS data team reference (R workflows for the ADC): https://nceas.github.io/datateam-training/reference/
