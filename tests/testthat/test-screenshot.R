# blocks with fixed heights so every distance can be added up by hand
block_page <- function(path) {
  writeLines(c(
    "<!DOCTYPE html><html><head><style>body, h2 { margin: 0 } h2 { height: 40px }</style></head><body>",
    "<div style='height: 300px'></div>",
    "<div id='first'><h2>First</h2><div style='height: 1200.6px'></div></div>",
    "<div id='second'><h2>Second</h2></div></body></html>"
  ), path)
  path
}

browser_or_skip <- function() tryCatch(find_browser(), error = function(e) skip(conditionMessage(e)))

test_that("the size is read from the bytes of a png", {
  path <- withr::local_tempfile(fileext = ".png")
  start <- as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52))
  # 4 * 256 + 116 is 1140 and 9 * 256 + 176 is 2480
  writeBin(c(start, as.raw(c(0, 0, 4, 116, 0, 0, 9, 176))), path)
  expect_equal(png_size(path), c(1140, 2480))
  writeLines("this is text and not a picture at all", path)
  expect_error(png_size(path), "not a png")
})

test_that("the browser can be set by hand", {
  fake <- withr::local_tempfile()
  withr::local_envvar(CHROME_PATH = fake)
  expect_error(find_browser(), "not there")
  file.create(fake)
  expect_equal(find_browser(), fake)
})

test_that("the picture ends right above the section", {
  browser <- browser_or_skip()
  dir <- withr::local_tempdir()
  # a space and a hash would break a plain file address
  page <- block_page(file.path(dir, "my page #1.html"))
  before <- tools::md5sum(page)
  image <- file.path(dir, "img", "shot.png")
  expect_equal(capture_page(page, image, "first", 500L, browser), image)
  expect_equal(png_size(image), c(500, 300))
  # 300 + 40 + 1200.6 is 1540.6 and that is taller than the window used to measure
  capture_page(page, image, "second", 500L, browser)
  expect_equal(png_size(image), c(500, 1540))
  expect_equal(tools::md5sum(page), before)
  expect_equal(fread(source_path(image)), picture_source(page, image))
})

test_that("a failed capture leaves the old picture alone", {
  browser <- browser_or_skip()
  dir <- withr::local_tempdir()
  image <- file.path(dir, "old.png")
  writeLines("old", image)
  page <- block_page(file.path(dir, "page.html"))
  expect_error(capture_page(page, image, "third", 500L, browser), "no section called third")
  expect_error(capture_page(file.path(dir, "none.html"), image, browser = browser), "no page to capture")
  expect_error(capture_page(page, file.path(dir, "old.jpg"), browser = browser), "has to be a .png")
  expect_equal(readLines(image), "old")
  expect_false(file.exists(source_path(image)))
})

test_that("a browser that fails or saves nothing is an error", {
  dir <- withr::local_tempdir()
  fake <- function(lines) {
    path <- file.path(dir, "browser.sh")
    writeLines(c("#!/bin/sh", lines), path)
    Sys.chmod(path, "755")
    path
  }
  page <- block_page(file.path(dir, "page.html"))
  image <- file.path(dir, "shot.png")
  expect_error(capture_page(page, image, browser = fake(c("echo broken >&2", "exit 3"))), "browser failed: broken")
  # answers the question about the height and then does nothing
  expect_error(capture_page(page, image, browser = fake("echo '<html data-top=\"300\">'")), "did not save a picture")
  expect_false(file.exists(image))
})

test_that("the committed picture was taken of the committed page", {
  image <- repo_path("docs", "img", "tearsheet.png")
  # run scripts/screenshot.R again when this fails
  expect_equal(fread(source_path(image)), picture_source(repo_path("docs", "tearsheet.html"), image))
  expect_equal(png_size(image)[1], 1140)
  readme <- readLines(repo_path("README.md"), encoding = "UTF-8")
  expect_match(readme, "](docs/img/tearsheet.png)", fixed = TRUE, all = FALSE)
  expect_match(readme, "Rscript scripts/screenshot.R", fixed = TRUE, all = FALSE)
})
