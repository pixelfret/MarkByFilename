MARK PHOTOS BY FILENAME - Lightroom Classic plug-in
====================================================

INSTALL (once)
1. Unzip. You get a folder called "MarkByFilename.lrplugin".
   Put it somewhere permanent, e.g. Documents\Lightroom Plugins\
2. Lightroom Classic > File > Plug-in Manager... > Add
   Select the "MarkByFilename.lrplugin" folder > Done.

USE
1. FIRST make a catalog backup (File > Catalog Settings > Back up catalog,
   or simply copy your .lrcat file while Lightroom is closed).
2. Go to the Library module.
3. Library menu > Plug-in Extras > Mark photos by filename...
4. Type names or parts of names separated by ; or , (Enter starts the search),
   or paste a list (one per line), and/or pick a folder with your old exports.
   Optionally: only search inside one catalog folder (section 2).
5. Choose what to do (stars, color, Pick, keyword, collection).
6. Leave "TEST RUN" ticked the first time and click Start.
   Read the report. If it looks right, run again with TEST RUN off.

HOW MATCHING WORKS
- Case, folder and extension are ignored: "IMG_1234.jpg" finds "IMG_1234.CR2".
- Optional loose matching drops endings like -Edit, -2, (1), - kopie
  when there is no exact match. Those hits are listed separately in the report.
- Optional partial matching: if still nothing is found, file names that
  CONTAIN the text are found ("R6__3813" finds "2019 R6__3813.CR3", but not
  "R6__38130"). Min. 4 characters; more than 50 hits = skipped as too vague.
- Virtual copies are skipped.
- If one name matches several photos (e.g. IMG_0001 from two cameras/years),
  they are listed in the report and put in the collection
  "Mark by filename - check multiple matches" so you can review them.

UNDO
Edit > Undo "Mark photos by filename" works right after a run.
A report is also saved to your Desktop: "Mark by filename - report.txt".
