program _522_NLP_TermDesk;

{
  NLP demo 522 - terminology consistency desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_522_NLP_TermDesk.

  One product note written by three teams.  The same object appears as iPhone 15,
  iPhone15, iphone 15 and 苹果手机 15; WeChat appears as 微信, WeChat, wechat and 威信.
  The desk counts every surface form listed in a hand agreed glossary, groups them,
  elects the most used spelling as the suggestion and reports how many spots a copy
  editor has to touch to leave one spelling per term.

  Command line:
    --selftest        scan, check, capture the window, exit
    --clicks          scan, move the gate, press every button, capture
    --shot=<file>     scan and capture to <file>
    --resize          scan, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _522_TermForm,
  NLPDemo.Kit;

var
  AppForm: TTermForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 522 TermDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TTermForm, AppForm);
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
