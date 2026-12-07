# Mark Photos by Filename

A Lightroom Classic plug-in that finds photos in your catalog by file name and marks them with a star rating, color label, Pick flag, keyword and/or collection.

It's useful when old selections (for example from ACDSee) only survive as exported copies: point the plug-in at the export folder, and it marks the originals in Lightroom.

## Install

1. Download this repository (Code › Download ZIP) and unzip it.
2. Put the `MarkByFilename.lrplugin` folder somewhere permanent.
3. In Lightroom Classic: **File › Plug-in Manager › Add**, select the folder, then click **Done**.

## Use

1. Back up your catalog first.
2. In the Library module: **Library › Plug-in Extras › Mark photos by filename…**
3. Type file names or parts of names, separated by `;` or `,` (Enter starts the search), or paste a list with one name per line. You can also use all file names in a folder of exported photos.
4. Optionally limit the search to one folder of your catalog (section 2). Otherwise the whole catalog is searched.
5. Choose the actions: stars, color, Pick, keyword or collection.
6. Leave **Test run** ticked the first time, read the report, then run it again for real.

## How matching works

- It ignores the folder, the extension and upper/lower case: `IMG_1234.jpg` finds `IMG_1234.CR2`.
- Optional loose matching: if there's no exact match, it also tries without endings like `-Edit`, `-2`, `(1)` or `- kopie`. These matches are listed separately in the report.
- Optional partial matching: if there's still no match, it finds file names that *contain* the text. `R6__3813` finds `2019-05-03 R6__3813.CR3` and `R6__3813-Edit.tif`, but not `R6__38130.CR3`, because numbers are never cut in half. The text must be at least 4 characters. If more than 50 photos match, the name is skipped as too vague. These matches are listed separately in the report.
- It skips virtual copies.
- If a name matches several photos, they're listed in the report and added to the collection *Mark by filename - check multiple matches*.
- It can skip catalog photos that are inside the export folder itself.
- By default it never lowers an existing rating.

The report is saved to your Desktop as `Mark by filename - report.txt`. **Edit › Undo** reverses a run.

## Ideas

- Match on the date and time the photo was taken, so renamed exports are found and same-named photos can be told apart.
