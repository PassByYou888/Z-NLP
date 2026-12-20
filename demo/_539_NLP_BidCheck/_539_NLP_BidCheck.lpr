program _539_NLP_BidCheck;

{
  NLP demo 539 - bid eligibility review desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_539_NLP_BidCheck.

  Ten synthetic bidder packages for one opening day, 2026-04-10.  Every package
  carries a licence, a qualification grade and expiry, a safety licence, a track
  record, a project manager certificate, a bid bond, a credit record and a
  signature; nine of them are checkable by rule alone.  The desk answers, per
  bidder: is anything disqualifying (废标), is anything correctable before the
  deadline (补正), and what is the first thing the reviewer has to open.

  Deterministic and auditable: dates are compared against the fixed opening day in
  the core, never against the system clock, so the result does not drift.

  Command line:
    --selftest        review everything, check, capture, exit
    --clicks          press every button, filter, pick a row, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     review and capture to <file>
}
{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _539_BidCore,
  _539_BidForm,
  NLPDemo.Kit;

var
  AppForm: TBidForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 539 BidCheck';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TBidForm, AppForm);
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
