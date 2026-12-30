find_browser <- function() {
  given <- Sys.getenv("CHROME_PATH")
  if (nzchar(given)) {
    if (!file.exists(given)) stop("CHROME_PATH points to a file that is not there: ", given)
    return(given)
  }
  on_path <- Sys.which(c("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome"))
  # on a mac chrome is not on the path
  places <- c(on_path[nzchar(on_path)], "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
  found <- unname(places[file.exists(places)])
  if (length(found) == 0) stop("no Chrome or Chromium found, install one or set CHROME_PATH")
  found[1]
}

# opens one local page without a window and gives back what chrome prints
run_browser <- function(browser, page, width, height, action) {
  # an empty profile so nobody's own settings or zoom get in
  profile <- tempfile("chrome")
  on.exit(unlink(profile, recursive = TRUE))
  args <- c(
    "--headless=new", "--no-first-run", "--disable-gpu", "--hide-scrollbars",
    # one image pixel per page pixel also on a retina screen
    "--force-device-scale-factor=1",
    paste0("--user-data-dir=", profile), sprintf("--window-size=%d,%d", width, height), action, paste0("file://", page)
  )
  out <- processx::run(browser, args, timeout = 60, error_on_status = FALSE)
  if (out$timeout) stop("the browser did not finish within 60 seconds")
  if (out$status != 0) stop("the browser failed: ", out$stderr)
  out$stdout
}

# pixels from the top of the page to the heading of one section
section_top <- function(browser, page, width, section) {
  # the script goes in a copy so the page itself stays without one
  marked <- tempfile(fileext = ".html")
  on.exit(unlink(marked))
  file.copy(page, marked)
  cat(
    "\n<script>addEventListener('load', () => {",
    sprintf("const heading = document.querySelector('#%s h2');", section),
    # rounded down so the line above the heading stays out
    "if (heading) document.documentElement.dataset.top = Math.floor(heading.getBoundingClientRect().top);",
    "});</script>\n",
    file = marked, append = TRUE
  )
  html <- run_browser(browser, normalizePath(marked), width, 1000L, "--dump-dom")
  top <- regmatches(html, regexec("<html[^>]* data-top=\"([0-9]+)\"", html))[[1]][2]
  if (is.na(top)) stop("the page has no section called ", section)
  as.integer(top)
}

# width and height sit at a fixed place in every png
png_size <- function(path) {
  head <- readBin(path, "raw", 24)
  if (length(head) < 24 || !identical(head[2:4], charToRaw("PNG"))) stop("not a png file: ", path)
  readBin(head[17:24], "integer", n = 2, size = 4, endian = "big")
}

# says which page the picture was taken of
source_path <- function(image) sub("\\.png$", "_source.csv", image)

picture_source <- function(page, image) {
  files <- c(page, image)
  data.table::data.table(file = basename(files), md5 = unname(tools::md5sum(files)))
}

# the page from its top down to the heading of the section in until
capture_page <- function(page, image, until = "drawdown", width = 1140L, browser = find_browser()) {
  if (!file.exists(page)) stop("no page to capture: ", page)
  if (!endsWith(image, ".png")) stop("the picture has to be a .png file: ", image)
  # short plain names so spaces in a folder cannot break the address
  work <- tempfile("capture")
  dir.create(work)
  on.exit(unlink(work, recursive = TRUE))
  copy <- file.path(normalizePath(work), "page.html")
  file.copy(page, copy)
  height <- section_top(browser, copy, width, until)
  shot <- file.path(dirname(copy), "page.png")
  run_browser(browser, copy, width, height, paste0("--screenshot=", shot))
  # chrome can end without an error and without a picture
  if (!file.exists(shot)) stop("the browser did not save a picture")
  if (!identical(png_size(shot), c(width, height))) stop("the picture does not have the size that was asked for")
  dir.create(dirname(image), recursive = TRUE, showWarnings = FALSE)
  # the old picture is only replaced once the new one is fine
  if (!file.copy(shot, image, overwrite = TRUE)) stop("could not write ", image)
  data.table::fwrite(picture_source(page, image), source_path(image))
  image
}
