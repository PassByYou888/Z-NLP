program _516_NLP_SentimentDesk;

{
  NLP demo 516 - sentence level sentiment curve.  Lazarus/FPC port of the Delphi
  VCL project S:\NLP_Demo\_516_NLP_SentimentDesk.

  One long product review goes in; every sentence is scored on its own and drawn
  as a bar above or below a zero line.  The neutral band is a slider, so the
  reader can move the line between "statement" and "opinion" without re-running
  the analyser.

  Startup needs nlp_data\lexicon (and GBK\ beside the exe for the tokenizer);
  every artefact is written next to the executable as <exe>_<what>.<ext>.

  Command line:
    --selftest        analyse, sweep the band, verify every claim, export CSV
    --clicks          press every button and drag the band slider
    --shot=<file>     analyse, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _516_CurveForm,
  NLPDemo.Kit;

var
  AppForm: TCurveForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 516 SentimentDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TCurveForm, AppForm);
  try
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
