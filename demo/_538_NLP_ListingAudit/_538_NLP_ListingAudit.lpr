program _538_NLP_ListingAudit;

{
  NLP demo 538 - cross-border listing audit desk.  Lazarus/FPC port of the Delphi
  VCL project S:\NLP_Demo\_538_NLP_ListingAudit.

  Twenty synthetic listings across five marketplaces and nine categories.  Each one
  is a SKU, a platform and site, a category, a title, a bullet and a certificate
  string; the desk decides, with named rules only, whether the listing can go up:

    * a banned expression in the title or bullet (absolute, medical, permanent
      wording) - the reason a listing is suppressed after upload;
    * a missing certificate where the category forces one (electronics FCC/CE,
      cosmetics FDA/CPNP/HSA, children and toys CPC, food FDA/HALAL/USDA, medical
      FDA/510K);
    * a title over the platform limit (Amazon 200, Shopee 120, others 100), or a
      keyword pile of more than five separators;
    * site conventions (no metric abbreviations on a US title, no English
      "Wireless" on a German one).

  Banned word or missing certificate makes it 高, a title problem 中, and a listing
  with no blocking item 低 - it goes straight to the ordinary review queue.  Every
  row carries a cleaned title draft, so the operator receives a fix, not a verdict.

  Command line:
    --selftest        audit everything, check, capture, exit
    --clicks          press every button, filter, pick a row, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     audit and capture to <file>
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _538_ListingCore,
  _538_ListingForm,
  NLPDemo.Kit;

var
  AppForm: TListingForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 538 ListingAudit';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TListingForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _538_ListingCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _538_ListingCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
