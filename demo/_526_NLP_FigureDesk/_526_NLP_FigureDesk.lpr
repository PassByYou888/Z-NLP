program _526_NLP_FigureDesk;

{
  NLP demo 526 - figure desk for a quarterly note.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_526_NLP_FigureDesk.

  Twelve lines of numbers with units (万元 / 亿 / % / 个百分点 / 天 / 成).  Every figure
  is normalised to one base, then four checks run: quarters vs stated total, fee share,
  paid ratio, and price x buyers against revenue.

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
  _526_FigureForm,
  NLPDemo.Kit;

var
  AppForm: TFigureForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 526 FigureDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TFigureForm, AppForm);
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
