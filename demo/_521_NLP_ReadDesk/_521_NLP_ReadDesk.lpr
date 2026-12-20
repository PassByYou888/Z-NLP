program _521_NLP_ReadDesk;

{
  NLP demo 521 - readability desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_521_NLP_ReadDesk.

  Ten sentences from a notice nobody wants to read.  Each sentence is measured on
  the three things a copy editor looks at: how long it runs, how many clauses it
  chains with commas, and how many of its words the corpus has seen fewer than
  thirty times.  The three measures become one penalty score, and a slider moves
  the length gate so the editor can see what would be flagged at 30, 40 or 50
  characters.

  Command line:
    --selftest        measure, check, capture the window, exit
    --clicks          measure, move the gate, press every button, capture
    --shot=<file>     measure and capture to <file>
    --resize          measure, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _521_ReadForm,
  NLPDemo.Kit;

var
  AppForm: TReadForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 521 ReadDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TReadForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Halt(1);
      end;
  end;
  EvidenceFinish;
end.
