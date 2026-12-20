program _528_NLP_RewriteDesk;

{
  NLP demo 528 - query rewrite desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_528_NLP_RewriteDesk.

  Twelve customer questions are pushed through normalisation, a spoken-to-
  canonical phrase table and the synonyms the article itself uses, then searched
  twice (original text, expanded text).  The desk shows, per question, where the
  expected article landed before and after, and exports the comparison.

  Command line:
    --selftest        rewrite, compare, check, capture, exit
    --clicks          press every button, select a row, capture
    --shot=<file>     compute and capture to <file>
    --resize          compute, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _528_RewriteCore,
  _528_RewriteForm,
  NLPDemo.Kit;

var
  AppForm: TRewriteForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 528 RewriteDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TRewriteForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _528_RewriteCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
