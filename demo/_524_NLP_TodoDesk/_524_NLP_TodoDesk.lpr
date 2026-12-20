program _524_NLP_TodoDesk;

{
  NLP demo 524 - action items out of a meeting transcript.  Lazarus/FPC port of the
  Delphi VCL project S:\NLP_Demo\_524_NLP_TodoDesk.

  Fourteen utterances from a weekly sync.  A name list, a deadline word list and the
  position of both inside the clause extract three fields per line: owner, due, and
  the action with the deadline and the owner marker stripped out.  Lines that cannot
  supply two of the three are dropped; lines with owner and due are "可派发".

  Command line:
    --selftest        extract, check, capture the window, exit
    --clicks          extract, toggle the filter, press every button, capture
    --shot=<file>     extract and capture to <file>
    --resize          extract, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _524_TodoForm,
  NLPDemo.Kit;

var
  AppForm: TTodoForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 524 TodoDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TTodoForm, AppForm);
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
