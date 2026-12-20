program _540_NLP_HazardDesk;

{
  NLP demo 540 - safety hazard reporting and grading desk.  Lazarus/FPC port of
  the Delphi VCL project S:\NLP_Demo\_540_NLP_HazardDesk.

  24 synthetic shift-leader reports across 14 locations of one plant.  Each
  report is classified into a hazard family, graded major / medium / minor, given
  an owning department and a rectification deadline, merged with earlier reports
  from the same location and family, and flagged overdue against a fixed audit
  day (2026-04-15).

  The ledger lives next to the exe as _540_NLP_HazardDesk_data_hazards.csv; when
  that file is missing the built-in set is used instead, so the pair can still be
  copied anywhere and run.  Dates are compared against the fixed audit day in the
  core, never against the system clock, so the result does not drift.

  Command line:
    --selftest        grade everything, check, capture, exit
    --clicks          press every button, filter, pick a row, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     grade and capture to <file>
}
{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _540_HazardCore,
  _540_HazardForm,
  NLPDemo.Kit;

var
  AppForm: THazardForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 540 HazardDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(THazardForm, AppForm);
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
