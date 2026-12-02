#--------------------------------------------------------------------------------------------------------#
# Build EML metadata for one Arctic Data Center package from EVOME dashboard exports, then upload.
#
# Usage
# -----
# from the command line:
#     Rscript adc_package.R step pkg_dir shared_dir [node]
#     Rscript adc_package.R fetch pkg_dir shared_dir package_doi
# from R or RStudio (source() only loads the functions; nothing runs until adc() is called):
#     source('adc_package.R')
#     adc(step, pkg_dir, shared_dir='shared', node='test', doi=NULL)
#
# Notes
# -----
# - run the steps in order: `template` -> (fill in anything reported as missing) -> `eml` -> `upload`
# - to add data files to a package that is already on the ADC, run `fetch` first
#    - `fetch` downloads the package's current EML from the ADC to pkg_dir/existing/
#    - when pkg_dir/existing/ is there, `eml` adds the new files, dates, locations, keywords, and creators
#      to the downloaded EML, and `upload` sends it as a new version of the existing package
# - each data file in the package must have been run through the EVOME dashboard; these exports are used:
#    - <base>.txt - cleaned tab-delimited data
#    - <base>_metadata_datasheet.csv - Section 8.4 datasheet metadata (one row)
#    - <base>_metadata_variables.csv - Section 8.3 variable metadata (one row per column)
# - attributes_*.txt are written from the variable metadata, so they don't need to be filled in by hand
# - `site` and `site_key` columns are set to categorical and their codes are defined from the sites table
# - boolean columns get TRUE/FALSE definitions; other categorical columns need definitions in catvars_*.txt
# - `eml` stops if the title or abstract fails the ADC quality checks (title 7-40 words, abstract 100+ words)
# - `upload` writes eml/<pkg>_metadata_upload.xml, a copy of the EML with the identifiers ADC curators expect
#   (packageId = EML identifier; each data table's id = its file's identifier, plus a download URL)
# - `upload` reads the token from the DATAONE_TOKEN environment variable, never from this script
#    - get the token from arcticdata.io (or test.arcticdata.io): My profile > Settings > Authentication Token
#    - test and production tokens are different
# - upload to the test node first, check the landing page, then upload to production
#
# Parameters
# ----------
# step - one of `fetch` (optional; only for adding files to a package on the ADC), `template`, `eml`, `upload`
# pkg_dir - directory for one data package, containing:
#    - package_info.txt - tab delimited key/value: title, sensitivity (non-sensitive, de-identified, sensitive);
#        not needed when adding files to a package on the ADC
#    - abstract.txt, methods.txt - package-specific text
#    - personnel.txt - EMLassemblyline format; creator and contact rows for this package
#    - keywords.txt (optional) - package keywords, added to shared keywords
#    - ethics.txt (optional) - Ethical Research Practices statement; replaces the shared statements
#    - tables.txt (optional) - tab delimited with columns `file` and `description` for each data file
#    - dashboard/ - the three EVOME dashboard exports above for each data file in this package
# shared_dir - directory with files used by every package:
#    - project_personnel.txt - EMLassemblyline format; PI row with project/funding info and other PI/co-PI rows, added to package personnel
#    - project_keywords.txt - keywords used by every package (eg EVOME)
#    - award.txt - tab delimited with columns funderName, funderIdentifier, awardNumber, title, awardUrl
#    - project_ethics.txt - Ethical Research Practices statement for permits that cover all of EVOME
#    - ethics_<krewe>.txt (optional) - added to project_ethics.txt for packages with data from that krewe (eg ethics_fish_krewe.txt)
#    - sites.txt - EVOME sites table (site_key, site_label, site, region, latlong, ...)
#    - units_map.txt (optional) - tab delimited `dashboard_unit` and `eml_unit` to add to the default unit map
# node - `test` (default) or `prod`; only used by `upload` (adding files to a package on the ADC requires `prod`)
# package_doi (doi in adc()) - only used by `fetch`; DOI of the newest version of the package on the ADC,
#     eg 10.18739/A2XXXXXXX
# - from the command line, pkg_dir and shared_dir are relative to the working directory;
#   in adc(), they are relative to the directory this script is in (eg evome_adc/)
# - a stop with a TO DO list ends the command with exit status 1; in R it ends the adc() call and leaves R running
#--------------------------------------------------------------------------------------------------------#

library(EMLassemblyline)
library(EML)
library(data.table)

options(datatable.fread.datatable=FALSE)

find_script_dir <- function(){
    #----------------------------------------------------------------#
    # DIRECTORY THIS SCRIPT IS IN
    #
    # Notes
    # -----
    # - source() keeps the file it is reading as `ofile` in its frame (checked first, so this also
    #   works when another script that was run with Rscript sources this one)
    # - Rscript passes the script it runs as --file=
    # - falls back to the working directory
    #----------------------------------------------------------------#
    for (i in rev(seq_len(sys.nframe()))){
        f <- sys.frame(i)$ofile
        if (!is.null(f)) return(dirname(normalizePath(f)))
    }
    file_arg <- sub('^--file=', '', grep('^--file=', commandArgs(trailingOnly=FALSE), value=TRUE))
    if (length(file_arg) == 1) return(dirname(normalizePath(file_arg)))
    return(getwd())
}
SCRIPT_DIR <- find_script_dir()

# dashboard unit strings -> EML standard unit names (eml-unitDictionary)
# (non-ASCII written as \u escapes so the script reads the same in any locale)
UNIT_MAP <- data.frame(
    dashboard_unit=c('\u00b0C', '\u00b0F', '%', 'meters', 'centimeters', 'millimeters',
                     'm\u00b2', 'cm\u00b2', 'hectares', 'grams', 'kg', 'mg', 'kPa',
                     'pH scale', 'unitless', 'decimal degrees N', 'decimal degrees E'),
    eml_unit=c('celsius', 'fahrenheit', 'percent', 'meter', 'centimeter', 'millimeter',
               'squareMeter', 'squareCentimeters', 'hectare', 'gram', 'kilogram', 'milligram', 'kilopascal',
               'dimensionless', 'dimensionless', 'degree', 'degree'))

# EVOME standard: YYYY-MM-DD or YYYY-MM-DDTHH:MM:SSZ
DATE_FORMATS <- c('date'='YYYY-MM-DD', 'datetime'='YYYY-MM-DDThh:mm:ssZ')

# EVOME standard: NA = value expected but not recorded (reason, if any, in the comment column);
#                 empty cell = field does not apply to the observation
NA_EXPLANATION <- 'Value expected but could not be recorded; the reason, if documented, is in the comment column'
BLANK_NOTE <- 'Empty cells indicate the field does not apply to the observation.'

# column names used for coordinates when the variable metadata doesn't have decimal degree units
LAT_NAMES <- c('lat', 'latitude', 'decimal_latitude')
LON_NAMES <- c('lon', 'long', 'longitude', 'decimal_longitude')

# dashboard `license` values the ADC accepts (exact matches only) -> license key
LICENSES <- c('CC0-1.0'='CC0', 'CC-BY-4.0'='CCBY')

# data file extensions (exact) -> DataONE format
DATA_FORMATS <- c('txt'='text/tsv', 'tsv'='text/tsv', 'csv'='text/csv')

# license text written by the ADC web form, so the form shows the license as selected
LICENSE_TEXT <- c(
    'CC0'='This work is dedicated to the public domain under the Creative Commons Universal 1.0 Public Domain Dedication. To view a copy of this dedication, visit https://creativecommons.org/publicdomain/zero/1.0/.',
    'CCBY'='This work is licensed under the Creative Commons Attribution 4.0 International License. To view a copy of this license, visit http://creativecommons.org/licenses/by/4.0/.')

# ADC metadata quality checks (arctic-data-center suite)
MIN_ABSTRACT_WORDS <- 100    # required
TITLE_WORDS <- c(7, 40)       # required; more than 20 gets a warning
MIN_DEFINITION_WORDS <- 4    # recommended

EML_FORMATS <- c('https://eml.ecoinformatics.org/eml-2.2.0', 'eml://ecoinformatics.org/eml-2.1.1')

# columns of tab-delimited input files; `required` columns need a value on every line,
# other columns can be left off the header or left blank
INPUT_COLUMNS <- list(
    personnel=list(columns=c('givenName', 'middleInitial', 'surName', 'organizationName', 'electronicMailAddress',
                             'userId', 'role', 'projectTitle', 'fundingAgency', 'fundingNumber'),
                   required=c('givenName', 'surName', 'role')),
    keywords=list(columns=c('keyword', 'keywordThesaurus'), required='keyword'),
    tables=list(columns=c('file', 'description'), required='file'),
    award=list(columns=c('funderName', 'funderIdentifier', 'awardNumber', 'title', 'awardUrl'),
               required=c('funderName', 'awardNumber', 'title')),
    units_map=list(columns=c('dashboard_unit', 'eml_unit'), required=c('dashboard_unit', 'eml_unit')),
    sites=list(columns=c('site_key', 'site_label', 'site', 'latlong'), required=c('site', 'site_label', 'latlong'),
               keep_other=TRUE),
    catvars=list(columns=c('attributeName', 'code', 'definition'), required=c('attributeName', 'code'))
)
MAX_KEYWORD_WORDS <- c(warn=2, stop=3)    # keywords longer than warn get a warning; longer than stop stop the script
ORCID_PATTERN <- '[0-9]{4}-[0-9]{4}-[0-9]{4}-[0-9]{3}[0-9X]'
# roles in project_personnel.txt that are listed with the PI in the project personnel
# (a second `PI` row would make a separate relatedProject in EMLassemblyline)
PROJECT_ROLES <- c('principalInvestigator', 'coPrincipalInvestigator', 'collaboratingPrincipalInvestigator')
EMAIL_PATTERN <- '^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$'

print(format(Sys.time(), format="%B %d %Y %T"))

read_info <- function(pkg_dir){
    #----------------------------------------------------------------#
    # READ package_info.txt INTO A NAMED LIST
    #----------------------------------------------------------------#
    f <- file.path(pkg_dir, 'package_info.txt')
    if (!file.exists(f)) return(list())
    # key and value are split at the first tab, so a value can't be cut off by a later tab
    lines <- sub('\r$', '', readLines(f, warn=FALSE, encoding='UTF-8'))
    lines[1] <- sub('^\ufeff', '', lines[1])
    lines <- lines[grepl('\t', lines, fixed=TRUE)]
    keys <- trimws(sub('\t.*$', '', lines))
    values <- trimws(sub('^[^\t]*\t', '', lines))
    info <- setNames(as.list(values), keys)
    return(info)
}

is_update <- function(){
    #----------------------------------------------------------------#
    # TRUE IF `fetch` HAS BEEN RUN FOR THIS PACKAGE DIRECTORY
    #----------------------------------------------------------------#
    return(file.exists(existing_eml) & file.exists(existing_ids))
}

print_mode <- function(){
    #----------------------------------------------------------------#
    # SAY WHETHER THIS IS A NEW PACKAGE OR FILES ADDED TO ONE ON THE ADC
    #----------------------------------------------------------------#
    if (is_update()){
        ids <- read_existing_ids()
        print(paste('adding files to the package on the ADC:', ids$package))
    } else {
        print(paste('building a new package:', basename(pkg_dir)))
    }
}

read_existing_ids <- function(){
    #----------------------------------------------------------------#
    # READ existing/existing_package.txt WRITTEN BY `fetch`
    #----------------------------------------------------------------#
    ids <- fread(existing_ids, sep='\t', header=FALSE, col.names=c('key', 'value'))
    return(setNames(as.list(ids$value), ids$key))
}

read_datasheets <- function(data_dir, pkg_dir){
    #----------------------------------------------------------------#
    # READ ALL *_metadata_datasheet.csv EXPORTS IN dashboard/
    #
    # Notes
    # -----
    # - one row per data file; `registered_filename` is the cleaned data file
    # - adds `variables_file` and `description` columns
    # - description comes from tables.txt if present, otherwise the file name
    # - stops if tables.txt lists a file that is not in the dashboard exports
    #----------------------------------------------------------------#
    files <- list.files(data_dir, pattern='_metadata_datasheet\\.csv$', full.names=TRUE)
    if (length(files) == 0){
        stop(paste('no *_metadata_datasheet.csv files in', data_dir))
    }
    sheets <- rbindlist(lapply(files, fread, colClasses='character'), fill=TRUE)
    sheets <- as.data.frame(sheets)
    sheets[is.na(sheets)] <- ''
    # each export is named <base>_metadata_datasheet.csv / <base>_metadata_variables.csv, where <base>.<ext> is
    # the registered_filename in the datasheet
    base <- tools::file_path_sans_ext(sheets$registered_filename)
    mismatch <- basename(files) != paste0(base, '_metadata_datasheet.csv')
    if (any(mismatch)){
        stop(paste('datasheet export name does not match its registered_filename:', paste(basename(files)[mismatch], collapse=', ')))
    }
    sheets$variables_file <- paste0(base, '_metadata_variables.csv')
    unknown_ext <- !tools::file_ext(sheets$registered_filename) %in% names(DATA_FORMATS)
    if (any(unknown_ext)){
        stop(paste0('data files must be ', paste(names(DATA_FORMATS), collapse=', '), ': ',
                    paste(sheets$registered_filename[unknown_ext], collapse=', ')))
    }

    # ADC file names: letters, numbers, hyphens, and underscores (plus the extension)
    bad_names <- sheets$registered_filename[!grepl('^[A-Za-z0-9_-]+\\.[A-Za-z0-9]+$', sheets$registered_filename)]
    if (length(bad_names) > 0){
        stop(paste('ADC file names can only use letters, numbers, hyphens, and underscores:', paste(bad_names, collapse=', ')))
    }

    # make sure exports are all there
    for (f in c(sheets$registered_filename, sheets$variables_file)){
        if (!file.exists(file.path(data_dir, f))){
            stop(paste('missing dashboard export:', f))
        }
    }

    # table descriptions
    sheets$description <- sheets$registered_filename
    if (file.exists(file.path(pkg_dir, 'tables.txt'))){
        tables <- read_tab(file.path(pkg_dir, 'tables.txt'), INPUT_COLUMNS$tables)$data
        unknown <- tables$file[!tables$file %in% sheets$registered_filename]
        if (length(unknown) > 0){
            stop(paste('tables.txt lists files that are not in the dashboard exports:', paste(unknown, collapse=', ')))
        }
        has_desc <- sheets$registered_filename %in% tables$file
        sheets$description[has_desc] <- tables$description[match(sheets$registered_filename[has_desc], tables$file)]
    }
    no_desc <- sheets$registered_filename[sheets$description == sheets$registered_filename]
    if (length(no_desc) > 0){
        print(paste('WARNING: no description in tables.txt, using file name as description for:', paste(no_desc, collapse=', ')))
    }
    return(sheets)
}

read_sites <- function(shared_dir){
    #----------------------------------------------------------------#
    # READ EVOME SITES TABLE AND SPLIT latlong INTO latitude/longitude
    #----------------------------------------------------------------#
    sites <- read_tab(file.path(shared_dir, 'sites.txt'), INPUT_COLUMNS$sites)$data
    # latlong is "latitude, longitude"
    latlong <- strsplit(sites$latlong, ',', fixed=TRUE)
    bad <- sapply(latlong, length) != 2
    if (!any(bad)){
        sites$latitude <- suppressWarnings(as.numeric(trimws(sapply(latlong, `[`, 1))))
        sites$longitude <- suppressWarnings(as.numeric(trimws(sapply(latlong, `[`, 2))))
        bad <- is.na(sites$latitude) | is.na(sites$longitude)
    }
    if (any(bad)){
        stop(paste('latlong in sites.txt must be "latitude, longitude" for:', paste(sites$site[bad], collapse=', ')))
    }
    return(sites)
}

get_unit_map <- function(shared_dir){
    #----------------------------------------------------------------#
    # DEFAULT UNIT MAP PLUS ANY ADDITIONS IN shared/units_map.txt
    #----------------------------------------------------------------#
    # - rows in units_map.txt override default rows with the same dashboard_unit
    unit_map <- UNIT_MAP
    if (file.exists(file.path(shared_dir, 'units_map.txt'))){
        extra <- read_tab(file.path(shared_dir, 'units_map.txt'), INPUT_COLUMNS$units_map)$data
        unit_map <- rbind(extra[, c('dashboard_unit', 'eml_unit')], unit_map)
    }
    unit_map$dashboard_unit <- enc2utf8(unit_map$dashboard_unit)
    return(unit_map)
}

read_raw_table <- function(data_file){
    #----------------------------------------------------------------#
    # READ A CLEANED DATA FILE WITH EVERY VALUE AS TEXT
    #
    # Notes
    # -----
    # - `NA` stays the string 'NA' and empty cells stay '' so the two can be told apart
    #----------------------------------------------------------------#
    df <- read.delim(data_file, colClasses='character', na.strings=character(0), quote='"',
                     comment.char='', check.names=FALSE, encoding='UTF-8')
    return(df)
}

variables_to_attributes <- function(variables, data_file, unit_map){
    #-------------------------------------------------------------------------#
    # CONVERT DASHBOARD VARIABLE METADATA TO AN EMLassemblyline attributes TABLE
    #
    # Notes
    # -----
    # - integer/float -> numeric (needs an EML unit), date/datetime -> Date
    # - categorical/boolean and site/site_key -> categorical
    # - everything else (string, key_id, key_label) -> character
    # - NA is declared as the missing value code for every column (EVOME standard: value expected but not recorded)
    # - columns with empty cells get BLANK_NOTE added to their definition
    #   (EML missing value codes can't be empty, so empty cells are described instead)
    #-------------------------------------------------------------------------#
    # match row order to the column order of the data file
    raw <- read_raw_table(data_file)
    header <- colnames(raw)
    if (!setequal(header, variables$short_name)){
        stop(paste('variable metadata does not match columns in', basename(data_file)))
    }
    variables <- variables[match(header, variables$short_name), ]

    type <- variables$inferred_type
    class <- rep('character', nrow(variables))
    class[type %in% c('integer', 'float')] <- 'numeric'
    class[type %in% c('date', 'datetime')] <- 'Date'
    class[type %in% c('categorical', 'boolean') | variables$short_name %in% c('site', 'site_key')] <- 'categorical'

    # units only for numeric columns
    unit <- rep('', nrow(variables))
    is_num <- class == 'numeric'
    dashboard_units <- variables$units[is_num]
    eml_units <- unit_map$eml_unit[match(enc2utf8(dashboard_units), unit_map$dashboard_unit)]
    unmapped <- unique(dashboard_units[is.na(eml_units)])
    if (length(unmapped) > 0){
        stop(paste0('no EML unit for: ', paste(unmapped, collapse=', '),
                    ' (in ', basename(data_file), '); add to shared/units_map.txt'))
    }
    unit[is_num] <- eml_units

    date_format <- rep('', nrow(variables))
    is_date <- class == 'Date'
    date_format[is_date] <- DATE_FORMATS[type[is_date]]

    has_blank <- sapply(header, function(col) any(trimws(raw[[col]]) == ''))
    definition <- ifelse(variables$description != '', variables$description, variables$data_type_long_name)
    definition[has_blank] <- paste(sub('\\.?\\s*$', '.', definition[has_blank]), BLANK_NOTE)

    attributes <- data.frame(attributeName=variables$short_name,
                             attributeDefinition=definition,
                             class=class,
                             unit=unit,
                             dateTimeFormatString=date_format,
                             missingValueCode='NA',
                             missingValueCodeExplanation=NA_EXPLANATION)

    # ADC recommends definitions of at least MIN_DEFINITION_WORDS words
    n_words <- sapply(strsplit(trimws(variables$description), '\\s+'), function(x) sum(x != ''))
    short <- variables$short_name[n_words < MIN_DEFINITION_WORDS]
    if (length(short) > 0){
        print(paste0('WARNING: ', basename(data_file), ' descriptions shorter than ', MIN_DEFINITION_WORDS,
                     ' words (edit in the dashboard): ', paste(short, collapse=', ')))
    }
    return(attributes)
}

find_coordinate_column <- function(variables, unit, names){
    #----------------------------------------------------------------#
    # NAME OF THE LATITUDE OR LONGITUDE COLUMN, OR NA IF THERE ISN'T ONE
    #
    # Notes
    # -----
    # - uses dashboard units (`decimal degrees N` / `decimal degrees E`) first, then column names
    #----------------------------------------------------------------#
    col <- variables$short_name[variables$units == unit]
    if (length(col) == 0){
        col <- variables$short_name[tolower(variables$short_name) %in% names]
    }
    if (length(col) > 1){
        stop(paste0('more than one ', unit, ' column (', paste(col, collapse=', '), '); keep one in the dashboard'))
    }
    return(ifelse(length(col) == 1, col, NA))
}

get_locations <- function(sheets, data_dir, sites){
    #-----------------------------------------------------------------------------#
    # BUILD GEOGRAPHIC COVERAGE FROM SITE CODES AND ANY COORDINATES IN THE DATA
    #
    # Notes
    # -----
    # - every data file needs a `site` column, and every record a site code from sites.txt
    # - when records have their own coordinates, each site's coverage is the bounding box of
    #   those coordinates, not the site's coordinates from sites.txt
    # - sites with no coordinates in the data use the point from sites.txt
    # - stops if a file has no `site` column, or a record's site is blank, NA, or not in sites.txt
    #-----------------------------------------------------------------------------#
    records <- list()
    for (i in seq_len(nrow(sheets))){
        f <- sheets$registered_filename[i]
        raw <- read_raw_table(file.path(data_dir, f))
        variables <- fread(file.path(data_dir, sheets$variables_file[i]), colClasses='character', encoding='UTF-8')
        variables[is.na(variables)] <- ''

        # site code for each record
        if (!'site' %in% colnames(raw)){
            stop(paste0('no `site` column in ', f, '; every data file needs the EVOME site code (eg CHAN) for each record'))
        }
        site <- raw$site
        no_site <- which(site %in% c('', 'NA'))
        if (length(no_site) > 0){
            rows <- paste(head(no_site, 10), collapse=', ')
            if (length(no_site) > 10) rows <- paste0(rows, ', ...')
            stop(paste0('`site` is blank or NA in ', f, ' (data rows ', rows, '); every record needs a site code'))
        }
        unknown <- unique(site[!site %in% sites$site])
        if (length(unknown) > 0){
            stop(paste0('site codes not in sites.txt (', f, '): ', paste(unknown, collapse=', ')))
        }

        # coordinates for each record, if the file has them
        lat_col <- find_coordinate_column(variables, 'decimal degrees N', LAT_NAMES)
        lon_col <- find_coordinate_column(variables, 'decimal degrees E', LON_NAMES)
        lat <- lon <- rep(NA_real_, nrow(raw))
        if (!is.na(lat_col) & !is.na(lon_col)){
            lat <- suppressWarnings(as.numeric(raw[[lat_col]]))
            lon <- suppressWarnings(as.numeric(raw[[lon_col]]))
        }
        records[[f]] <- data.frame(site=site, lat=lat, lon=lon)
    }
    records <- do.call(rbind, records)
    has_coord <- !is.na(records$lat) & !is.na(records$lon)

    bbox <- function(desc, lat, lon){
        data.frame(geographicDescription=desc,
                   northBoundingCoordinate=max(lat), southBoundingCoordinate=min(lat),
                   eastBoundingCoordinate=max(lon), westBoundingCoordinate=min(lon))
    }
    geo <- list()
    for (code in sort(unique(records$site))){
        desc <- paste0(sites$site_label[sites$site == code], ', Alaska, USA')
        use <- has_coord & records$site %in% code
        if (any(use)){
            geo[[code]] <- bbox(desc, records$lat[use], records$lon[use])
        } else {
            geo[[code]] <- bbox(desc, sites$latitude[sites$site == code], sites$longitude[sites$site == code])
        }
    }
    return(do.call(rbind, geo))
}

fill_catvars <- function(template_dir, sites){
    #----------------------------------------------------------------#
    # FILL site/site_key AND BOOLEAN DEFINITIONS IN catvars_*.txt
    #
    # Notes
    # -----
    # - only fills blank definitions, so hand-written ones are kept
    # - returns one line per catvars file and column with codes that still need a definition
    #----------------------------------------------------------------#
    booleans <- c('TRUE'='true', 'FALSE'='false', 'yes'='yes', 'no'='no', '1'='true', '0'='false')
    blank <- c()
    for (f in list.files(template_dir, pattern='^catvars_.*\\.txt$', full.names=TRUE)){
        catvars <- read_tab(f, INPUT_COLUMNS$catvars)$data
        catvars$definition[is.na(catvars$definition)] <- ''
        todo <- catvars$definition == ''

        is_site <- todo & catvars$attributeName == 'site'
        catvars$definition[is_site] <- sites$site_label[match(catvars$code[is_site], sites$site)]
        is_key <- todo & catvars$attributeName == 'site_key'
        catvars$definition[is_key] <- sites$site_label[match(catvars$code[is_key], sites$site_key)]
        is_bool <- todo & !is_site & !is_key & catvars$code %in% names(booleans)
        catvars$definition[is_bool] <- booleans[catvars$code[is_bool]]

        fwrite(catvars, f, sep='\t', quote=FALSE, na='NA')
        still_blank <- is.na(catvars$definition) | catvars$definition == ''
        for (col in unique(catvars$attributeName[still_blank])){
            codes <- catvars$code[still_blank & catvars$attributeName == col]
            blank <- c(blank, paste0(file.path(basename(dirname(dirname(f))), 'templates', basename(f)), ', `', col, '`: ',
                                     paste(codes, collapse=', ')))
        }
    }
    return(blank)
}

write_personnel <- function(pkg_dir, shared_dir, template_dir){
    #----------------------------------------------------------------#
    # COMBINE project_personnel.txt AND PACKAGE personnel.txt INTO templates/
    #
    # Notes
    # -----
    # - shared rows come first so the shared PI row sets the project
    # - duplicate rows are dropped
    # - stops if there is no creator or no contact
    #----------------------------------------------------------------#
    files <- c(file.path(shared_dir, 'project_personnel.txt'), file.path(pkg_dir, 'personnel.txt'))
    files <- files[file.exists(files)]
    personnel <- rbindlist(lapply(files, function(f) read_tab(f, INPUT_COLUMNS$personnel)$data), fill=TRUE)
    personnel <- unique(as.data.frame(personnel))
    personnel[is.na(personnel)] <- ''
    # EMLassemblyline only writes ORCIDs given as the bare 19-character ID;
    # accept exactly <ID> or exactly https://orcid.org/<ID>
    orcid <- '[0-9]{4}-[0-9]{4}-[0-9]{4}-[0-9]{3}[0-9X]'
    is_url <- grepl(paste0('^https://orcid\\.org/', orcid, '$'), personnel$userId)
    personnel$userId[is_url] <- sub('https://orcid.org/', '', personnel$userId[is_url], fixed=TRUE)
    bad_orcid <- personnel$userId != '' & !grepl(paste0('^', orcid, '$'), personnel$userId)
    if (any(bad_orcid)){
        stop(paste('userId is not an ORCID for:', paste(unique(personnel$surName[bad_orcid]), collapse=', ')))
    }
    for (role in c('creator', 'contact')){
        if (!role %in% tolower(personnel$role)){
            stop(paste0('no ', role, ' in personnel.txt; add one to ', file.path(pkg_dir, 'personnel.txt')))
        }
    }
    # the ADC web form requires an email for each contact
    no_email <- tolower(personnel$role) == 'contact' & personnel$electronicMailAddress == ''
    if (any(no_email)){
        stop(paste('contacts need an email address:', paste(personnel$surName[no_email], collapse=', ')))
    }
    fwrite(personnel, file.path(template_dir, 'personnel.txt'), sep='\t', quote=FALSE)
}

get_license <- function(sheets){
    #----------------------------------------------------------------#
    # LICENSE FROM DATASHEET METADATA: CC0-1.0 -> CC0, CC-BY-4.0 -> CCBY; ANYTHING ELSE STOPS
    #----------------------------------------------------------------#
    licenses <- unique(sheets$license)
    if (length(licenses) > 1){
        stop(paste('data files have different licenses:', paste(licenses, collapse=', ')))
    }
    if (!licenses %in% names(LICENSES)){
        stop(paste0('license must be ', paste(names(LICENSES), collapse=' or '), ' (the only licenses the ADC accepts); found: ', licenses))
    }
    return(unname(LICENSES[licenses]))
}

metadata_problems <- function(info, pkg_dir, sheets){
    #----------------------------------------------------------------#
    # LIST PROBLEMS WITH PACKAGE AND DATASHEET METADATA THAT STOP `eml`
    #
    # Notes
    # -----
    # - title and abstract lengths are ADC quality checks (title 7-40 words, abstract >= 100 words)
    # - title, sensitivity, and abstract are only checked for a new package; an update keeps the existing ones
    # - collection dates must be ISO 8601 (EVOME standard), eg 2025-07-12 or 2025-07-12T10:30:00-08:00
    # - returns a character vector, empty if there are no problems
    #----------------------------------------------------------------#
    problems <- c()
    info_file <- file.path(basename(pkg_dir), 'package_info.txt')
    abstract_file <- file.path(basename(pkg_dir), 'abstract.txt')
    count_words <- function(x) sum(strsplit(trimws(paste(x, collapse=' ')), '\\s+')[[1]] != '')

    if (!is_update()){
        if (is.null(info$title) || trimws(info$title) == ''){
            problems <- c(problems, paste(info_file, 'has no title'))
        } else {
            n_title <- count_words(info$title)
            if (n_title < TITLE_WORDS[1] | n_title > TITLE_WORDS[2]){
                problems <- c(problems, paste0('the title has ', n_title, ' words; the ADC requires ', TITLE_WORDS[1], '-',
                                               TITLE_WORDS[2], ' (', info_file, ')'))
            } else if (n_title > 20){
                print(paste('WARNING: the title has', n_title, 'words; the ADC recommends 20 or fewer'))
            }
        }
        if (is.null(info$sensitivity) || !info$sensitivity %in% c('non-sensitive', 'de-identified', 'sensitive')){
            problems <- c(problems, paste(info_file, 'needs sensitivity: non-sensitive, de-identified, or sensitive'))
        }
        if (!file.exists(file.path(pkg_dir, 'abstract.txt'))){
            problems <- c(problems, paste(abstract_file, 'is missing'))
        } else {
            n_abstract <- count_words(readLines(file.path(pkg_dir, 'abstract.txt'), warn=FALSE, encoding='UTF-8'))
            if (n_abstract < MIN_ABSTRACT_WORDS){
                problems <- c(problems, paste0('the abstract has ', n_abstract, ' words; the ADC requires at least ',
                                               MIN_ABSTRACT_WORDS, ' (', abstract_file, ')'))
            }
        }
    }

    # collection dates, per data file
    iso <- '^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}(:[0-9]{2})?(Z|[+-][0-9]{2}:[0-9]{2})?)?$'
    sheet_files <- file.path(basename(pkg_dir), 'dashboard',
                             paste0(tools::file_path_sans_ext(sheets$registered_filename), '_metadata_datasheet.csv'))
    for (field in c('collection_start', 'collection_end')){
        x <- sheets[[field]]
        blank <- x == ''
        bad <- !blank & (!grepl(iso, x) | is.na(as.Date(substr(x, 1, 10), format='%Y-%m-%d')))
        for (i in which(blank)){
            problems <- c(problems, paste0(field, ' is blank for ', sheets$registered_filename[i],
                                           ' (fill it in the dashboard, or in ', sheet_files[i], ')'))
        }
        for (i in which(bad)){
            problems <- c(problems, paste0(field, ' is "', x[i], '" in ', sheet_files[i],
                                           '; dates must be YYYY-MM-DD (ISO 8601)'))
        }
    }
    return(problems)
}

print_todo <- function(problems, blank, heading, warnings=c()){
    #----------------------------------------------------------------#
    # PRINT A TO DO LIST OF METADATA PROBLEMS AND UNDEFINED CODES
    #
    # Notes
    # -----
    # - blank comes from fill_catvars; definitions go in the `definition` column of each catvars file
    # - warnings are listed last and don't stop the script
    #----------------------------------------------------------------#
    rule <- strrep('=', 80)
    cat('\n', rule, '\n', heading, '\n\n', sep='')
    for (p in problems) cat('  - ', p, '\n', sep='')
    if (length(blank) > 0){
        if (length(problems) > 0) cat('\n')
        cat('  - fill in the `definition` column for these codes:\n')
        for (b in blank) cat('      ', b, '\n', sep='')
        cat('    (site codes and true/false are filled in already)\n')
    }
    if (length(warnings) > 0){
        if (length(problems) > 0 | length(blank) > 0) cat('\n')
        cat('  - check these (warnings only):\n')
        for (w in warnings) cat('      ', w, '\n', sep='')
    }
    cat(rule, '\n\n', sep='')
}

stop_for_problems <- function(problems, blank, step, warnings=c()){
    #----------------------------------------------------------------#
    # PRINT EVERY PROBLEM, THEN STOP THE STEP
    #
    # Notes
    # -----
    # - signals an `adc_stop` error: the command line exits with status 1 (see the end of this script);
    #   in R, the adc() call ends with a one-line message and R keeps running
    #----------------------------------------------------------------#
    print_todo(problems, blank, paste0('`', step, '` STOPPED. TO DO, then run `', step, '` again:'), warnings)
    stop(structure(class=c('adc_stop', 'error', 'condition'),
                   list(message=paste0('`', step, '` stopped; fix the TO DO list above'), call=NULL)))
}

check_encoding <- function(pkg_dir, shared_dir){
    #----------------------------------------------------------------#
    # LIST INPUT FILES THAT ARE NOT UTF-8
    #
    # Notes
    # -----
    # - plain English text is the same in UTF-8 and other encodings, so only files with accented or
    #   other non-English characters can fail; Excel's "Tab Delimited Text" doesn't save those as UTF-8
    # - UTF-16 files (Excel's "UTF-16 Unicode Text") start with a byte order mark and are named as such
    # - dashboard exports are checked too, in case they were opened and saved in another program
    # - returns a character vector of problems, empty if there are none
    #----------------------------------------------------------------#
    files <- c(list.files(pkg_dir, pattern='\\.txt$', full.names=TRUE),
               list.files(file.path(pkg_dir, 'templates'), pattern='^catvars_.*\\.txt$', full.names=TRUE),
               list.files(file.path(pkg_dir, 'dashboard'), pattern='\\.(txt|tsv|csv)$', full.names=TRUE),
               list.files(shared_dir, pattern='\\.txt$', full.names=TRUE))
    problems <- c()
    for (f in files){
        name <- f
        for (d in c(dirname(pkg_dir), dirname(shared_dir))){
            if (startsWith(f, paste0(d, '/'))){
                name <- substring(f, nchar(d) + 2)
                break
            }
        }
        how <- ifelse(dirname(f) == file.path(pkg_dir, 'dashboard'),
                      'download it again from the dashboard, and avoid opening and saving it in Excel',
                      paste('save it as UTF-8: in a text editor, choose UTF-8 when saving; Excel\'s "Tab Delimited Text"',
                            'does not save accented characters as UTF-8, so for those use a text editor or Google Sheets',
                            '(File > Download > Tab-separated values)'))
        bom <- readBin(f, 'raw', n=2)
        if (length(bom) == 2 && (identical(bom, as.raw(c(0xff, 0xfe))) | identical(bom, as.raw(c(0xfe, 0xff))))){
            problems <- c(problems, paste0(name, ' is saved as UTF-16 (eg Excel\'s "UTF-16 Unicode Text"); ', how))
            next
        }
        lines <- suppressWarnings(readLines(f, warn=FALSE))
        bad <- which(!validUTF8(lines))
        if (length(bad) > 0){
            shown <- iconv(lines[bad[1]], 'UTF-8', 'UTF-8', sub='?')
            problems <- c(problems, paste0(name, ' is not UTF-8 (line', ifelse(length(bad) > 1, 's ', ' '),
                                           paste(head(bad, 10), collapse=', '), ifelse(length(bad) > 10, ', ...', ''),
                                           '; ? marks the characters that can\'t be read: ', substr(shown, 1, 60), '); ', how))
        }
    }
    return(problems)
}

normalize_doi <- function(doi){
    #----------------------------------------------------------------#
    # PACKAGE DOI AS THE ADC IDENTIFIER: doi:10.xxxx/...
    #
    # Notes
    # -----
    # - accepts exactly 10.18739/A2..., doi:10.18739/A2..., or https://doi.org/10.18739/A2...
    #----------------------------------------------------------------#
    bare <- '^10\\.[0-9]{4,9}/[^[:space:]]+$'
    doi <- trimws(doi)
    if (grepl(bare, doi)) return(paste0('doi:', doi))
    for (prefix in c('doi:', 'https://doi.org/')){
        rest <- substring(doi, nchar(prefix) + 1)
        if (startsWith(doi, prefix) && grepl(bare, rest)) return(paste0('doi:', rest))
    }
    stop(paste0('the package DOI should look like 10.18739/A2XXXXXXX (as on the package\'s landing page); found: ', doi))
}

check_placeholders <- function(pkg_dir, shared_dir){
    #----------------------------------------------------------------#
    # STOP IF ANY INPUT FILE STILL HAS <...> PLACEHOLDER TEXT
    #
    # Notes
    # -----
    # - checks package text files and shared files
    # - placeholders come from the files in package_template/
    #----------------------------------------------------------------#
    files <- c(file.path(pkg_dir, c('package_info.txt', 'abstract.txt', 'methods.txt', 'personnel.txt',
                                    'keywords.txt', 'tables.txt', 'ethics.txt')),
               list.files(shared_dir, pattern='\\.txt$', full.names=TRUE))
    files <- files[file.exists(files)]
    found <- c()
    for (f in files){
        lines <- readLines(f, warn=FALSE, encoding='UTF-8')
        hits <- grep('<[^<>]+>', lines)
        if (length(hits) > 0){
            found <- c(found, paste0(f, ' (line ', paste(hits, collapse=', '), ')'))
        }
    }
    if (length(found) > 0){
        print(found)
        stop('replace the <...> placeholder text in the files above, or delete optional files that are not used')
    }
}

read_tab <- function(f, spec){
    #----------------------------------------------------------------#
    # READ A TAB-DELIMITED INPUT FILE AND CHECK ITS REQUIRED COLUMNS
    #
    # Notes
    # -----
    # - spec is an entry of INPUT_COLUMNS
    # - columns are split on tabs only; values are trimmed and surrounding double quotes removed
    # - lines with fewer columns than the header are padded with blanks, so optional columns at the
    #   end of a line (eg fundingAgency, fundingNumber) can be left off
    # - empty columns at the end of the header and of lines (left by spreadsheets) are dropped
    # - optional columns missing from the header are added as blanks; other columns are dropped
    #   unless spec$keep_other
    # - returns list(data=data.frame or NULL, problems=file-level problems,
    #   issues=data.frame of row (in data) and issue for problems on single lines)
    #----------------------------------------------------------------#
    name <- file.path(basename(dirname(f)), basename(f))
    lines <- sub('\r$', '', readLines(f, warn=FALSE, encoding='UTF-8'))
    lines[1] <- sub('^\ufeff', '', lines[1])    # UTF-8 byte order mark, if a program added one
    line_no <- which(trimws(lines) != '')
    if (length(line_no) == 0){
        return(list(data=NULL, problems=paste(name, 'is empty')))
    }
    # the extra '\t.' keeps empty values at the end of a line, which strsplit would drop
    fields <- lapply(strsplit(paste0(lines[line_no], '\t.'), '\t', fixed=TRUE), function(x){
        x <- trimws(head(x, -1))
        return(sub('^"(.*)"$', '\\1', x))
    })
    header <- fields[[1]]
    while (length(header) > 0 && header[length(header)] == '') header <- head(header, -1)
    missing <- setdiff(spec$required, header)
    if (length(missing) > 0){
        return(list(data=NULL, problems=paste0(name, ' has no column named ', paste0('`', missing, '`', collapse=', '),
                                               ' in its first line')))
    }

    issues <- data.frame(row=integer(0), issue=character(0))
    rows <- fields[-1]
    data <- matrix('', nrow=length(rows), ncol=length(header), dimnames=list(NULL, header))
    for (i in seq_along(rows)){
        r <- rows[[i]]
        if (length(r) > length(header)){
            if (any(r[(length(header) + 1):length(r)] != '')){
                issues <- rbind(issues, data.frame(row=i, issue='more columns than the first line'))
            }
            r <- head(r, length(header))
        }
        data[i, seq_along(r)] <- r
    }
    data <- as.data.frame(data, stringsAsFactors=FALSE, check.names=FALSE)
    for (col in setdiff(spec$columns, header)) data[[col]] <- rep('', nrow(data))
    if (!isTRUE(spec$keep_other)) data <- data[, spec$columns, drop=FALSE]

    # blank required values
    for (col in spec$required){
        for (i in which(data[[col]] == '')){
            issues <- rbind(issues, data.frame(row=i, issue=paste0('`', col, '` is blank')))
        }
    }
    attr(data, 'line_no') <- line_no[-1]
    return(list(data=data, problems=c(), issues=issues))
}

check_personnel <- function(personnel){
    #----------------------------------------------------------------#
    # CHECK EMAIL ADDRESSES AND ORCIDS ON EACH LINE OF A PERSONNEL FILE
    #
    # Notes
    # -----
    # - userId is the ORCID ID, eg 0000-0002-1017-9599, or https://orcid.org/ followed by the ID
    # - returns a data.frame of row and issue
    #----------------------------------------------------------------#
    issues <- data.frame(row=integer(0), issue=character(0))
    for (i in seq_len(nrow(personnel))){
        email <- personnel$electronicMailAddress[i]
        if (email != '' && !grepl(EMAIL_PATTERN, email)){
            issues <- rbind(issues, data.frame(row=i, issue=paste0('`electronicMailAddress` "', email, '" is not an email address')))
        }
        id <- personnel$userId[i]
        if (id != '' && !grepl(paste0('^(https://orcid\\.org/)?', ORCID_PATTERN, '$'), id)){
            issues <- rbind(issues, data.frame(row=i, issue=paste0('`userId` "', id, '" is not an ORCID ID')))
        }
        if (tolower(personnel$role[i]) == 'contact' && email == ''){
            issues <- rbind(issues, data.frame(row=i, issue='a contact needs an `electronicMailAddress`'))
        }
    }
    return(issues)
}

check_keywords <- function(keywords, name){
    #----------------------------------------------------------------#
    # FLAG KEYWORDS WITH TOO MANY WORDS
    #
    # Notes
    # -----
    # - each line is one keyword; several keywords typed on one line read as one long keyword
    # - more than MAX_KEYWORD_WORDS['stop'] words stops the script; more than MAX_KEYWORD_WORDS['warn'] is a warning
    # - returns list(stop=character vector, warn=character vector)
    #----------------------------------------------------------------#
    line_no <- attr(keywords, 'line_no')
    n <- lengths(strsplit(trimws(keywords$keyword), '[[:space:]]+'))
    stops <- which(n > MAX_KEYWORD_WORDS['stop'])
    warns <- which(n > MAX_KEYWORD_WORDS['warn'] & n <= MAX_KEYWORD_WORDS['stop'])
    return(list(
        stop=paste0(name, ' line ', line_no[stops], ': "', keywords$keyword[stops], '" is ', n[stops], ' words; a keyword can be at most ',
                    MAX_KEYWORD_WORDS['stop'], ' words. Put each keyword on its own line')[seq_along(stops)],
        warn=paste0(name, ' line ', line_no[warns], ': "', keywords$keyword[warns], '" is ', n[warns], ' words; keywords are usually ',
                    MAX_KEYWORD_WORDS['warn'], ' words or fewer')[seq_along(warns)]
    ))
}

keyword_warnings <- function(pkg_dir){
    #----------------------------------------------------------------#
    # WARNINGS FOR LONG KEYWORDS IN THE PACKAGE'S keywords.txt
    #----------------------------------------------------------------#
    f <- file.path(pkg_dir, 'keywords.txt')
    if (!file.exists(f)) return(c())
    keywords <- read_tab(f, INPUT_COLUMNS$keywords)$data
    if (is.null(keywords)) return(c())
    return(check_keywords(keywords, file.path(basename(pkg_dir), 'keywords.txt'))$warn)
}

describe_lines <- function(data, issues, name){
    #----------------------------------------------------------------#
    # ONE MESSAGE PER LINE WITH ISSUES, SHOWING HOW THE LINE WAS READ
    #
    # Notes
    # -----
    # - values in the wrong columns are almost always spaces typed in place of a tab, which
    #   can't be seen in most editors, so each line is shown column by column as it was read
    # - a contact without an email, on a line that is otherwise fine, gets a plain message
    #----------------------------------------------------------------#
    messages <- c()
    line_no <- attr(data, 'line_no')
    for (i in sort(unique(issues$row))){
        these <- issues$issue[issues$row == i]
        where <- paste0(name, ' line ', line_no[i])
        if (identical(these, 'a contact needs an `electronicMailAddress`')){
            messages <- c(messages, paste0(where, ': ', these))
            next
        }
        # show columns up to the last one with a value or the last required one
        values <- unlist(data[i, ])
        last <- max(c(which(values != ''), which(colnames(data) %in% attr(data, 'required'))), 1)
        width <- max(nchar(colnames(data)[1:last]))
        shown <- paste0(formatC(paste0(colnames(data)[1:last], ':'), width=-(width + 1)), ' ',
                        ifelse(values[1:last] == '', '(blank)', values[1:last]))
        messages <- c(messages, paste0(where, ': check the tabs on this line. The values do not line up with ',
                                       'the columns (', paste(these, collapse='; '), '), which usually means spaces ',
                                       'were typed in place of a tab. The line was read as:\n',
                                       paste0('        ', shown, collapse='\n')))
    }
    return(messages)
}

check_input_files <- function(pkg_dir, shared_dir){
    #----------------------------------------------------------------#
    # CHECK EVERY TAB-DELIMITED INPUT FILE BEFORE ANY STEP USES THEM
    #
    # Notes
    # -----
    # - returns a character vector of problems, empty if there are none
    #----------------------------------------------------------------#
    files <- list(
        list(file.path(shared_dir, 'project_personnel.txt'), 'personnel', TRUE),
        list(file.path(shared_dir, 'project_keywords.txt'), 'keywords', TRUE),
        list(file.path(shared_dir, 'award.txt'), 'award', TRUE),
        list(file.path(shared_dir, 'sites.txt'), 'sites', TRUE),
        list(file.path(shared_dir, 'units_map.txt'), 'units_map', FALSE),
        list(file.path(pkg_dir, 'personnel.txt'), 'personnel', TRUE),
        list(file.path(pkg_dir, 'keywords.txt'), 'keywords', FALSE),
        list(file.path(pkg_dir, 'tables.txt'), 'tables', FALSE)
    )
    for (f in list.files(file.path(pkg_dir, 'templates'), pattern='^catvars_.*\\.txt$', full.names=TRUE)){
        files <- c(files, list(list(f, 'catvars', FALSE)))
    }
    problems <- c()
    for (x in files){
        f <- x[[1]]
        if (!file.exists(f)){
            if (x[[3]]) problems <- c(problems, paste(file.path(basename(dirname(f)), basename(f)), 'is missing'))
            next
        }
        result <- read_tab(f, INPUT_COLUMNS[[x[[2]]]])
        problems <- c(problems, result$problems)
        if (is.null(result$data)) next
        issues <- result$issues
        if (x[[2]] == 'personnel') issues <- rbind(issues, check_personnel(result$data))
        attr(result$data, 'required') <- INPUT_COLUMNS[[x[[2]]]]$required
        problems <- c(problems, describe_lines(result$data, issues, file.path(basename(dirname(f)), basename(f))))
        if (x[[2]] == 'keywords'){
            problems <- c(problems, check_keywords(result$data, file.path(basename(dirname(f)), basename(f)))$stop)
        }
    }

    # package_info.txt: a key and a value on each line, separated by a tab
    f <- file.path(pkg_dir, 'package_info.txt')
    if (file.exists(f)){
        lines <- sub('\r$', '', readLines(f, warn=FALSE, encoding='UTF-8'))
        for (i in which(trimws(lines) != '' & !grepl('\t', lines, fixed=TRUE))){
            problems <- c(problems, paste0(basename(pkg_dir), '/package_info.txt line ', i,
                                           ' needs a tab between the key and the value: ', substr(lines[i], 1, 60)))
        }
    }

    return(problems)
}

make_templates <- function(){
    #----------------------------------------------------------------#
    # STEP 1: CREATE METADATA TEMPLATES FROM DASHBOARD EXPORTS
    #----------------------------------------------------------------#
    problems <- check_encoding(pkg_dir, shared_dir)
    if (length(problems) > 0) stop_for_problems(problems, c(), 'template')
    check_placeholders(pkg_dir, shared_dir)
    problems <- check_input_files(pkg_dir, shared_dir)
    if (length(problems) > 0) stop_for_problems(problems, c(), 'template')
    print_mode()
    dir.create(template_dir, showWarnings=FALSE)
    sheets <- read_datasheets(data_dir, pkg_dir)
    sites <- read_sites(shared_dir)
    unit_map <- get_unit_map(shared_dir)

    # EMLassemblyline's core templates, made fresh each run (it never overwrites existing files);
    # personnel, abstract, methods, and keywords are then replaced below
    core_files <- c('abstract.txt', 'additional_info.txt', 'intellectual_rights.txt', 'keywords.txt',
                    'methods.txt', 'personnel.txt')
    unlink(file.path(template_dir, core_files))
    template_core_metadata(path=template_dir, license=get_license(sheets))

    # shared PI/project rows first (first PI row sets the project), then package creators/contacts
    write_personnel(pkg_dir, shared_dir, template_dir)

    # package-specific text in place of the blank templates
    # (not needed when adding files to an existing package, which keeps its abstract and methods)
    for (f in c('abstract.txt', 'methods.txt')){
        if (file.exists(file.path(pkg_dir, f))){
            file.copy(file.path(pkg_dir, f), template_dir, overwrite=TRUE)
        } else if (!is_update()){
            print(paste('WARNING: missing', f, 'in', pkg_dir))
        }
    }

    # shared + package keywords, plus each krewe (eg willow_krewe -> willow krewe)
    keywords <- read_tab(file.path(shared_dir, 'project_keywords.txt'), INPUT_COLUMNS$keywords)$data
    if (file.exists(file.path(pkg_dir, 'keywords.txt'))){
        keywords <- rbind(keywords, read_tab(file.path(pkg_dir, 'keywords.txt'), INPUT_COLUMNS$keywords)$data)
    }
    krewes <- unique(sheets$krewe[sheets$krewe != ''])
    if (length(krewes) > 0) keywords <- rbind(keywords, data.frame(keyword=gsub('_', ' ', krewes), keywordThesaurus=''))
    fwrite(unique(keywords), file.path(template_dir, 'keywords.txt'), sep='\t', quote=FALSE)

    # attributes from dashboard variable metadata
    for (i in seq_len(nrow(sheets))){
        data_file <- file.path(data_dir, sheets$registered_filename[i])
        variables <- fread(file.path(data_dir, sheets$variables_file[i]), colClasses='character', encoding='UTF-8')
        variables[is.na(variables)] <- ''
        attributes <- variables_to_attributes(variables, data_file, unit_map)
        base <- tools::file_path_sans_ext(sheets$registered_filename[i])
        fwrite(attributes, file.path(template_dir, paste0('attributes_', base, '.txt')), sep='\t', quote=FALSE)
    }

    # locations from site codes and any coordinates in the data
    geo <- get_locations(sheets, data_dir, sites)
    fwrite(geo, file.path(template_dir, 'geographic_coverage.txt'), sep='\t', quote=FALSE)

    # categorical codes, with site and boolean definitions filled in
    # EMLassemblyline never overwrites catvars_*.txt, so each is rebuilt from the current data here,
    # keeping definitions already filled in for codes that are still in the data
    catvars_files <- list.files(template_dir, pattern='^catvars_.*\\.txt$', full.names=TRUE)
    old_defs <- lapply(catvars_files, function(f) read_tab(f, INPUT_COLUMNS$catvars)$data)
    names(old_defs) <- basename(catvars_files)
    unlink(catvars_files)
    template_categorical_variables(path=template_dir, data.path=data_dir)
    for (f in list.files(template_dir, pattern='^catvars_.*\\.txt$', full.names=TRUE)){
        old <- old_defs[[basename(f)]]
        if (is.null(old)) next
        catvars <- read_tab(f, INPUT_COLUMNS$catvars)$data
        idx <- match(paste(catvars$attributeName, catvars$code, sep='\t'), paste(old$attributeName, old$code, sep='\t'))
        keep <- !is.na(idx) & catvars$definition == ''
        catvars$definition[keep] <- old$definition[idx[keep]]
        fwrite(catvars, f, sep='\t', quote=FALSE, na='NA')
    }
    blank <- fill_catvars(template_dir, sites)

    # problems that will stop `eml`, reported now so they can be fixed in the same pass
    problems <- metadata_problems(read_info(pkg_dir), pkg_dir, sheets)

    print('templates written to:')
    print(template_dir)
    warnings <- keyword_warnings(pkg_dir)
    if (length(problems) > 0 | length(blank) > 0){
        print_todo(problems, blank, 'TO DO before running `eml`:', warnings)
    } else {
        if (length(warnings) > 0) print_todo(c(), c(), 'CHECK before running `eml`:', warnings)
        print('all categorical codes defined; next run `eml`')
    }
}

add_adc_fields <- function(eml, info, shared_dir, krewes, license){
    #----------------------------------------------------------------#
    # ADD ARCTIC DATA CENTER FIELDS THAT EMLassemblyline DOESN'T WRITE
    #
    # Notes
    # -----
    # - NSF award goes in project/award (what the ADC Funding field and portal Award Number rules use)
    # - other PIs and co-PIs in project_personnel.txt are moved from associatedParty to project/personnel
    #   (shown with the PI under Project Information only)
    # - data sensitivity is a dataset-level annotation (NCEAS SENSO ontology), so dataset needs an id
    # - Ethical Research Practices is a methodStep whose section title matches the ADC editor's
    #----------------------------------------------------------------#
    # award(s) - project comes from the PI row(s) in project_personnel.txt
    if (is.null(eml$dataset$project)){
        stop('no project in EML; add a PI row with projectTitle to project_personnel.txt')
    }
    awards <- read_tab(file.path(shared_dir, 'award.txt'), INPUT_COLUMNS$award)$data
    eml$dataset$project$award <- lapply(seq_len(nrow(awards)), function(i) as.list(awards[i, ]))

    # PI role as the ADC web form writes it (EMLassemblyline writes 'Principal Investigator')
    personnel <- as_eml_list(eml$dataset$project$personnel, 'individualName')
    for (i in seq_along(personnel)){
        if (identical(personnel[[i]]$role, 'Principal Investigator')) personnel[[i]]$role <- 'principalInvestigator'
    }
    # other PIs and co-PIs from project_personnel.txt next to the PI (EMLassemblyline lists them as associated parties,
    # so they are moved from there to the project)
    project_people <- read_tab(file.path(shared_dir, 'project_personnel.txt'), INPUT_COLUMNS$personnel)$data
    project_people <- project_people[project_people$role %in% PROJECT_ROLES, ]
    parties <- list()
    for (party in as_eml_list(eml$dataset$associatedParty, 'individualName')){
        name <- paste(unlist(party$individualName$givenName)[1], party$individualName$surName)
        if (!is.null(party$role) && party$role %in% PROJECT_ROLES && name %in% paste(project_people$givenName, project_people$surName)){
            personnel <- c(personnel, list(party))
        } else {
            parties <- c(parties, list(party))
        }
    }
    eml$dataset$project$personnel <- personnel
    eml$dataset$associatedParty <- if (length(parties) > 0) parties else NULL

    # license text as the ADC web form writes it
    eml$dataset$intellectualRights <- list(para=unname(LICENSE_TEXT[license]))

    # data sensitivity
    sensitivity <- list('non-sensitive'=c('http://purl.dataone.org/odo/SENSO_00000002', 'Non-sensitive data'),
                        'de-identified'=c('http://purl.dataone.org/odo/SENSO_00000003', 'De-identified data'),
                        'sensitive'=c('http://purl.dataone.org/odo/SENSO_00000004', 'Sensitive data'))[[info$sensitivity]]
    eml$dataset$id <- 'dataset'
    eml$dataset$annotation <- list(
        propertyURI=list(label='Data Sensitivity Category', propertyURI='http://purl.dataone.org/odo/SENSO_00000005'),
        valueURI=list(label=sensitivity[2], valueURI=sensitivity[1])
    )

    # ethical research practices
    # package statement if there is one, otherwise shared statement + one for each krewe in the package
    ethics_files <- file.path(pkg_dir, 'ethics.txt')
    if (file.exists(ethics_files)){
        print('ethics statement from: ethics.txt in the package directory (shared ethics files not used)')
    } else {
        krewes <- sort(unique(krewes))
        krewe_files <- character(0)
        if (length(krewes) > 0) krewe_files <- file.path(shared_dir, paste0('ethics_', krewes, '.txt'))
        no_file <- krewes[!file.exists(krewe_files)]
        ethics_files <- c(file.path(shared_dir, 'project_ethics.txt'), krewe_files)
        ethics_files <- ethics_files[file.exists(ethics_files)]
        print(paste('ethics statement from:', paste(file.path(basename(shared_dir), basename(ethics_files)), collapse=', ')))
        if (length(no_file) > 0){
            print(paste0('no ethics file for krewe: ', paste(no_file, collapse=', '),
                         ' (no krewe-specific permits added; create ', paste0('ethics_', no_file, '.txt', collapse=', '),
                         ' in ', basename(shared_dir), '/ if there are any)'))
        }
    }
    ethics <- paste(unlist(lapply(ethics_files, readLines, warn=FALSE, encoding='UTF-8')), collapse=' ')
    ethics <- gsub('\\s+', ' ', trimws(ethics))
    # emld stores a TextType section as an XML string, so the text is escaped and wrapped by hand
    esc <- function(x) gsub('>', '&gt;', gsub('<', '&lt;', gsub('&', '&amp;', x, fixed=TRUE), fixed=TRUE), fixed=TRUE)
    section <- paste0('<title>Ethical Research Practices</title><para>', esc(ethics), '</para>')
    ethics_step <- list(description=list(section=section))
    eml$dataset$methods$methodStep <- c(as_eml_list(eml$dataset$methods$methodStep, 'description'), list(ethics_step))

    return(eml)
}

get_d1_client <- function(node){
    #----------------------------------------------------------------#
    # CONNECT TO THE ADC TEST OR PRODUCTION NODE WITH DATAONE_TOKEN
    #----------------------------------------------------------------#
    library(dataone)
    library(datapack)
    token <- Sys.getenv('DATAONE_TOKEN')
    if (node == 'prod'){
        if (token != '') options(dataone_token=token)
        d1c <- D1Client('PROD', 'urn:node:ARCTIC')
    } else {
        if (token != '') options(dataone_test_token=token)
        d1c <- D1Client('STAGING', 'urn:node:mnTestARCTIC')
    }
    return(d1c)
}

get_metadata_id <- function(pkg){
    #----------------------------------------------------------------#
    # IDENTIFIER OF THE EML OBJECT IN A DOWNLOADED DataPackage
    #----------------------------------------------------------------#
    for (format in EML_FORMATS){
        meta_id <- selectMember(pkg, name='sysmeta@formatId', value=format)
        if (length(meta_id) > 0) return(meta_id[1])
    }
    stop('no EML metadata found in the existing package')
}

fetch_package <- function(package_doi){
    #-----------------------------------------------------------------------------#
    # OPTIONAL STEP: DOWNLOAD THE CURRENT EML OF A PACKAGE ON THE ADC TO pkg_dir/existing/
    #
    # Notes
    # -----
    # - package_doi is the DOI shown on the package's landing page, eg 10.18739/A2XXXXXXX
    #   (doi:10.18739/... and https://doi.org/10.18739/... also work)
    # - stops if a newer version of the package exists
    # - writes existing_metadata.xml and existing_package.txt (package DOI and EML identifier)
    #-----------------------------------------------------------------------------#
    if (is.na(package_doi)){
        stop(paste('give the package DOI, eg Rscript adc_package.R fetch pkg_dir shared_dir 10.18739/A2XXXXXXX',
                   'or adc(\'fetch\', pkg_dir, doi=\'10.18739/A2XXXXXXX\')'))
    }
    package_doi <- normalize_doi(package_doi)
    d1c <- get_d1_client('prod')
    pkg <- getDataPackage(d1c, identifier=package_doi, lazyLoad=TRUE, quiet=TRUE)
    if (is.null(pkg)){
        stop(paste('package not found on the ADC:', package_doi))
    }
    meta_id <- get_metadata_id(pkg)
    sysmeta <- getSystemMetadata(d1c@mn, meta_id)
    if (!is.na(sysmeta@obsoletedBy)){
        stop(paste('a newer version of', package_doi, 'exists; use the DOI of the newest version'))
    }
    dir.create(existing_dir, showWarnings=FALSE)
    writeBin(getObject(d1c@mn, meta_id), existing_eml)
    fwrite(data.frame(key=c('package', 'metadata_id'), value=c(package_doi, meta_id)),
           existing_ids, sep='\t', col.names=FALSE, quote=FALSE)

    print('wrote:')
    print(existing_eml)
}

as_eml_list <- function(x, key){
    #----------------------------------------------------------------#
    # MAKE A REPEATABLE EML ELEMENT A LIST OF ELEMENTS
    #
    # Notes
    # -----
    # - read_eml returns a single element (named list) when there is only one
    #----------------------------------------------------------------#
    # key is the child element that marks a single element (eg entityName for dataTable)
    if (is.null(x)) return(list())
    if (!is.null(names(x)) && (key %in% names(x) || any(names(x) != ''))) return(list(x))
    return(x)
}

merge_into_existing <- function(existing, new){
    #-----------------------------------------------------------------------------#
    # ADD NEW DATA TABLES, DATES, LOCATIONS, KEYWORDS, AND CREATORS TO EXISTING EML
    #
    # Notes
    # -----
    # - everything else in the existing EML (title, abstract, methods, ethics, funding) is kept
    # - a location with the same description as an existing one widens that bounding box
    #-----------------------------------------------------------------------------#
    # data tables
    old_tables <- as_eml_list(existing$dataset$dataTable, 'entityName')
    new_tables <- as_eml_list(new$dataset$dataTable, 'entityName')
    old_names <- sapply(old_tables, function(x) x$entityName)
    new_names <- sapply(new_tables, function(x) x$entityName)
    if (any(new_names %in% old_names)){
        stop(paste('already in the existing package:', paste(new_names[new_names %in% old_names], collapse=', ')))
    }
    existing$dataset$dataTable <- c(old_tables, new_tables)

    # dates - widen a single date range
    old_range <- existing$dataset$coverage$temporalCoverage$rangeOfDates
    new_range <- new$dataset$coverage$temporalCoverage$rangeOfDates
    if (!is.null(old_range)){
        begin <- min(old_range$beginDate$calendarDate, new_range$beginDate$calendarDate)
        end <- max(old_range$endDate$calendarDate, new_range$endDate$calendarDate)
        existing$dataset$coverage$temporalCoverage$rangeOfDates$beginDate$calendarDate <- begin
        existing$dataset$coverage$temporalCoverage$rangeOfDates$endDate$calendarDate <- end
    } else {
        print('WARNING: existing temporal coverage is not a single date range; update dates in the ADC web editor')
    }

    # locations
    geo <- as_eml_list(existing$dataset$coverage$geographicCoverage, 'geographicDescription')
    descs <- sapply(geo, function(x) x$geographicDescription)
    for (g in as_eml_list(new$dataset$coverage$geographicCoverage, 'geographicDescription')){
        i <- match(g$geographicDescription, descs)
        if (is.na(i)){
            geo <- c(geo, list(g))
            descs <- c(descs, g$geographicDescription)
        } else {
            old <- geo[[i]]$boundingCoordinates
            new_bc <- g$boundingCoordinates
            num <- function(a, b, f) as.character(f(as.numeric(a), as.numeric(b)))
            geo[[i]]$boundingCoordinates$northBoundingCoordinate <- num(old$northBoundingCoordinate, new_bc$northBoundingCoordinate, max)
            geo[[i]]$boundingCoordinates$southBoundingCoordinate <- num(old$southBoundingCoordinate, new_bc$southBoundingCoordinate, min)
            geo[[i]]$boundingCoordinates$eastBoundingCoordinate <- num(old$eastBoundingCoordinate, new_bc$eastBoundingCoordinate, max)
            geo[[i]]$boundingCoordinates$westBoundingCoordinate <- num(old$westBoundingCoordinate, new_bc$westBoundingCoordinate, min)
        }
    }
    existing$dataset$coverage$geographicCoverage <- geo

    # keywords not already in the existing EML go in one new keywordSet
    old_kw <- unlist(lapply(as_eml_list(existing$dataset$keywordSet, 'keyword'), function(x) unlist(x$keyword)))
    new_kw <- unlist(lapply(as_eml_list(new$dataset$keywordSet, 'keyword'), function(x) unlist(x$keyword)))
    add_kw <- unique(new_kw[!tolower(new_kw) %in% tolower(old_kw)])
    if (length(add_kw) > 0){
        existing$dataset$keywordSet <- c(as_eml_list(existing$dataset$keywordSet, 'keyword'),
                                         list(list(keyword=as.list(add_kw))))
    }

    # creators not already listed (matched on ORCID, then on full name)
    person_key <- function(p){
        id <- unlist(p$userId)
        is_orcid <- grepl('^https://orcid\\.org/[0-9]{4}-[0-9]{4}-[0-9]{4}-[0-9]{3}[0-9X]$', id)
        if (any(is_orcid)) return(id[is_orcid][1])
        return(tolower(paste(unlist(p$individualName$givenName), unlist(p$individualName$surName))))
    }
    old_creators <- as_eml_list(existing$dataset$creator, 'individualName')
    old_keys <- sapply(old_creators, person_key)
    for (p in as_eml_list(new$dataset$creator, 'individualName')){
        if (!person_key(p) %in% old_keys){
            old_creators <- c(old_creators, list(p))
            old_keys <- c(old_keys, person_key(p))
        }
    }
    existing$dataset$creator <- old_creators

    return(existing)
}

build_eml <- function(){
    #----------------------------------------------------------------#
    # STEP 2: RENDER TEMPLATES TO EML, ADD ADC FIELDS, VALIDATE
    #----------------------------------------------------------------#
    problems <- check_encoding(pkg_dir, shared_dir)
    if (length(problems) > 0) stop_for_problems(problems, c(), 'eml')
    check_placeholders(pkg_dir, shared_dir)
    problems <- check_input_files(pkg_dir, shared_dir)
    if (length(problems) > 0) stop_for_problems(problems, c(), 'eml')
    print_mode()
    dir.create(eml_dir, showWarnings=FALSE)
    info <- read_info(pkg_dir)
    sheets <- read_datasheets(data_dir, pkg_dir)
    package_id <- paste0(basename(pkg_dir), '_metadata')

    # title, abstract, sensitivity, and collection dates
    problems <- metadata_problems(info, pkg_dir, sheets)

    # categorical codes that still need definitions
    blank <- fill_catvars(template_dir, read_sites(shared_dir))
    warnings <- keyword_warnings(pkg_dir)
    if (length(problems) > 0 | length(blank) > 0) stop_for_problems(problems, blank, 'eml', warnings)
    if (length(warnings) > 0) print_todo(c(), c(), 'CHECK (`eml` continues):', warnings)

    # temporal coverage from datasheet collection dates (dates only, timezone dropped)
    starts <- format(as.Date(substr(sheets$collection_start, 1, 10)), '%Y-%m-%d')
    ends <- format(as.Date(substr(sheets$collection_end, 1, 10)), '%Y-%m-%d')

    # title is only used for new packages; an update keeps the existing title
    title <- ifelse(is_update(), 'update', info$title)
    make_eml(path=template_dir,
             data.path=data_dir,
             eml.path=eml_dir,
             dataset.title=title,
             temporal.coverage=c(min(starts), max(ends)),
             data.table=sheets$registered_filename,
             data.table.name=sheets$registered_filename,
             data.table.description=sheets$description,
             user.domain='ADC',
             package.id=package_id)

    # make_eml writes <package.id>.xml; read it back to add ADC fields (new package)
    # or to merge into the EML downloaded by `fetch` (files added to a package on the ADC)
    eml_file <- file.path(eml_dir, paste0(package_id, '.xml'))
    eml <- read_eml(eml_file)
    if (is_update()){
        eml <- merge_into_existing(read_eml(existing_eml), eml)
        print('ethics statement kept from the package on the ADC; permits for a krewe new to the package are added in the ADC web form')
    } else {
        eml <- add_adc_fields(eml, info, shared_dir, sheets$krewe[sheets$krewe != ''], get_license(sheets))
    }
    write_eml(eml, eml_file)

    valid <- eml_validate(eml_file)
    print(valid)
    if (!isTRUE(valid)){
        stop('EML is not valid; fix templates and re-run `eml`')
    }
    print('wrote:')
    print(eml_file)
}

link_eml_to_pids <- function(eml, meta_pid, file_pids){
    #-----------------------------------------------------------------------------#
    # SET IDENTIFIERS IN THE EML THE WAY ADC CURATORS DO BEFORE UPLOAD
    #
    # Notes
    # -----
    # - packageId is the identifier of the EML object
    # - each data table for an uploaded file gets the file's identifier as its id, and a download URL
    # - file_pids is named by file name; data tables already on the ADC are not changed
    #-----------------------------------------------------------------------------#
    eml$packageId <- meta_pid
    tables <- as_eml_list(eml$dataset$dataTable, 'entityName')
    for (i in seq_along(tables)){
        f <- tables[[i]]$physical$objectName
        if (!is.null(f) && f %in% names(file_pids)){
            pid <- file_pids[[f]]
            tables[[i]]$id <- pid
            tables[[i]]$physical$distribution <- list(online=list(url=list(
                URLencode(paste0('https://cn.dataone.org/cn/v2/resolve/', pid)), 'function'='download')))
        }
    }
    eml$dataset$dataTable <- tables
    return(eml)
}

upload_package <- function(){
    #----------------------------------------------------------------#
    # STEP 3: UPLOAD EML + CLEANED DATA FILES
    #
    # Notes
    # -----
    # - new package: uploaded as a private package (public=FALSE) for ADC curators to review
    # - existing package: the EML is replaced and new files are added as a new version;
    #   files already in the package are kept
    # - arctic-data-admins get changePermission on new objects so curators can edit and publish
    # - dashboard metadata csvs aren't uploaded; their content is in the EML
    #----------------------------------------------------------------#
    if (Sys.getenv('DATAONE_TOKEN') == ''){
        stop('set DATAONE_TOKEN in your environment before uploading')
    }
    problems <- check_encoding(pkg_dir, shared_dir)
    if (length(problems) > 0) stop_for_problems(problems, c(), 'upload')
    print_mode()
    if (is_update() & node != 'prod'){
        stop('adding files to a package on the ADC needs `prod`; the package only exists on the production server')
    }
    d1c <- get_d1_client(node)

    sheets <- read_datasheets(data_dir, pkg_dir)
    eml_file <- file.path(eml_dir, paste0(basename(pkg_dir), '_metadata.xml'))
    rules <- data.frame(subject='CN=arctic-data-admins,DC=dataone,DC=org', permission='changePermission')

    # identifiers for the EML and each data file, written into a copy of the EML
    new_pid <- function() paste0('urn:uuid:', uuid::UUIDgenerate())
    meta_pid <- new_pid()
    file_pids <- setNames(as.list(sapply(sheets$registered_filename, function(f) new_pid())), sheets$registered_filename)
    upload_file <- sub('\\.xml$', '_upload.xml', eml_file)
    write_eml(link_eml_to_pids(read_eml(eml_file), meta_pid, file_pids), upload_file)
    if (!isTRUE(eml_validate(upload_file))){
        stop(paste('EML with identifiers is not valid:', upload_file))
    }

    if (!is_update()){
        # new package: metadata first, then each data file documented by it
        dp <- new('DataPackage')
        meta <- new('DataObject', id=meta_pid, format=EML_FORMATS[1], filename=upload_file)
        dp <- addMember(dp, meta)
    } else {
        # package on the ADC: replace its EML with the merged EML
        # stop if the package changed on the ADC after `fetch`
        ids <- read_existing_ids()
        dp <- getDataPackage(d1c, identifier=ids$package, lazyLoad=TRUE, quiet=FALSE)
        meta_id <- get_metadata_id(dp)
        if (meta_id != ids$metadata_id){
            stop('the package changed on the ADC after `fetch`; run `fetch` with the newest DOI, then `eml` again')
        }
        dp <- replaceMember(dp, meta_id, replacement=upload_file, formatId=EML_FORMATS[1], newId=meta_pid)
    }
    for (f in sheets$registered_filename){
        format <- unname(DATA_FORMATS[tools::file_ext(f)])
        dat <- new('DataObject', id=file_pids[[f]], format=format, filename=file.path(data_dir, f))
        dp <- addMember(dp, dat, meta_pid)
    }

    resource_map <- uploadDataPackage(d1c, dp, public=FALSE, accessRules=rules, quiet=FALSE)

    print('uploaded package (resource map id):')
    print(resource_map)
}

set_paths <- function(pkg, shared, base){
    #----------------------------------------------------------------#
    # SET THE PACKAGE AND SHARED PATHS USED BY THE STEPS
    #
    # Notes
    # -----
    # - relative paths are taken from `base`; absolute paths (and ~) are used as given
    # - the paths are set in the environment the functions were defined in, where the steps look them up
    #----------------------------------------------------------------#
    resolve <- function(x){
        if (!grepl('^(/|~|[A-Za-z]:)', x)) x <- file.path(base, x)
        return(normalizePath(x, mustWork=FALSE))
    }
    pkg_dir <- resolve(pkg)
    shared_dir <- resolve(shared)
    for (d in c(pkg_dir, shared_dir)){
        if (!dir.exists(d)) stop(paste('directory not found:', d))
    }
    paths <- list(pkg_dir=pkg_dir,
                  shared_dir=shared_dir,
                  template_dir=file.path(pkg_dir, 'templates'),
                  existing_dir=file.path(pkg_dir, 'existing'),
                  existing_eml=file.path(pkg_dir, 'existing', 'existing_metadata.xml'),
                  existing_ids=file.path(pkg_dir, 'existing', 'existing_package.txt'),
                  data_dir=file.path(pkg_dir, 'dashboard'),
                  eml_dir=file.path(pkg_dir, 'eml'))
    list2env(paths, envir=environment(set_paths))
}

adc <- function(step, pkg_dir, shared_dir='shared', node='test', doi=NULL, base=SCRIPT_DIR){
    #----------------------------------------------------------------#
    # RUN ONE STEP: fetch, template, eml, OR upload
    #
    # Usage
    # -----
    # source('adc_package.R')
    # adc('template', 'willow_growth')
    # adc('eml', 'willow_growth')
    # adc('upload', 'willow_growth')               # test server
    # adc('upload', 'willow_growth', node='prod')  # production
    # adc('fetch', 'willow_growth', doi='10.18739/A2XXXXXXX')
    #
    # Notes
    # -----
    # - pkg_dir and shared_dir are relative to `base` (the directory this script is in) unless absolute
    # - `upload` reads the token from DATAONE_TOKEN, eg Sys.setenv(DATAONE_TOKEN='...')
    #----------------------------------------------------------------#
    steps <- c('fetch', 'template', 'eml', 'upload')
    if (length(step) != 1 || !step %in% steps){
        stop(paste('step must be one of:', paste(steps, collapse=', ')))
    }
    if (!node %in% c('test', 'prod')){
        stop('node must be `test` or `prod`')
    }
    set_paths(pkg_dir, shared_dir, base)
    assign('node', node, envir=environment(adc))
    if (step == 'fetch'){
        fetch_package(ifelse(is.null(doi), NA, doi))
    } else if (step == 'template'){
        make_templates()
    } else if (step == 'eml'){
        build_eml()
    } else {
        upload_package()
    }
    return(invisible(NULL))
}

# run from the command line (Rscript); when this file is sourced, nothing below runs
if (sys.nframe() == 0){
    args <- commandArgs(trailingOnly=TRUE)
    if (length(args) < 3){
        stop('usage: Rscript adc_package.R step pkg_dir shared_dir [node]  (or: fetch pkg_dir shared_dir package_doi)')
    }
    step <- args[1]
    node <- 'test'
    doi <- NULL
    if (length(args) >= 4){
        if (step == 'fetch') doi <- args[4] else node <- args[4]
    }
    tryCatch(adc(step, args[2], args[3], node=node, doi=doi, base=getwd()),
             adc_stop=function(e) quit(save='no', status=1))
}
