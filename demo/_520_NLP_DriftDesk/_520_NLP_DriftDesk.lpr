program _520_NLP_DriftDesk;

{
  NLP demo 520 - paragraph drift desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_520_NLP_DriftDesk.

  Eight paragraphs of one article; the desk asks, of every paragraph, which other
  paragraph of the same article it most resembles.  The cafe detour in the middle
  of a work-from-home review resembles none of them, and that is the drift.

  The tf-idf model is fitted on these eight paragraphs only (MinDF = 1), so a word
  used by a single paragraph still carries weight instead of disappearing from a
  million-document table.  Neighbour overlap (Jaccard over content words) is shown
  beside it as a second opinion.

  Command line:
    --selftest        analyse, check, capture the window, exit
    --clicks          analyse, move the threshold, press every button, capture
    --shot=<file>     analyse and capture to <file>
    --resize          analyse, shrink to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _520_DriftForm,
  NLPDemo.Kit;

var
  AppForm: TDriftForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 520 DriftDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TDriftForm, AppForm);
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
