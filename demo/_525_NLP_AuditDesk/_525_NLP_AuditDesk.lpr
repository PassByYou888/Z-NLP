program _525_NLP_AuditDesk;

{
  NLP demo 525 - audit desk for the automatic spell fixer.  Lazarus/FPC port of the
  Delphi VCL project S:\NLP_Demo\_525_NLP_AuditDesk.

  Reads <exe>_spell.csv (the CSV demo 512 writes) from its own folder and re-judges
  every single character edit: inside 《》 or “”, ASCII replaced, bigram turned into
  one the corpus never saw, or a common character replaced by a rare one.

  Command line:
    --selftest        re-judge everything, check, capture the window, exit
    --clicks          re-judge, toggle the filter, press every button, capture
    --shot=<file>     re-judge and capture to <file>
    --resize          re-judge, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _525_AuditForm,
  NLPDemo.Kit;

var
  AppForm: TAuditForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 525 AuditDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TAuditForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
