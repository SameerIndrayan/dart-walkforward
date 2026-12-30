# usage: Rscript scripts/screenshot.R [page.html] [picture.png]
for (f in list.files("R", full.names = TRUE)) source(f)

given <- commandArgs(TRUE)
page <- if (length(given) > 0) given[1] else "docs/tearsheet.html"
image <- if (length(given) > 1) given[2] else "docs/img/tearsheet.png"
# another page must not end up in the readme by accident
if (length(given) == 1) stop("say where the picture of ", page, " should go")
invisible(capture_page(page, image))
size <- png_size(image)
cat("wrote", image, "from", page, "with", size[1], "by", size[2], "pixels\n")
