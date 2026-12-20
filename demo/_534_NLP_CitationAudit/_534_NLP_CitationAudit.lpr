program _534_NLP_CitationAudit;

{
  NLP demo 535 - maintenance work-order triage desk.  Lazarus/FPC port of the
  Delphi VCL project S:\NLP_Demo\_534_NLP_CitationAudit.

  Thirty synthetic repair tickets from sixteen assets on four production lines.
  Each one carries a symptom, a stated cause, an action and a spare part; the desk
  turns that prose into a record a planner can act on:

    * fault family from the first clause of the cause, so a hydraulic contamination
      note that mentions a cooler stays hydraulic and is not filed as cooling;
    * repeat groups by asset + family - three cooling failures on one compressor
      become one review item, while two different faults on one machine stay apart;
    * nearest historical tickets by character-bigram Jaccard over symptom and cause,
      with a bonus for the same asset and for an identical cause;
    * a technician card: symptom, cause, action, part, three neighbours and the
      advice that follows from the group size.

  Deterministic and auditable: every number comes from a rule in the core, no model
  and no weights, so a planner can retrace any figure by hand.

  Command line:
    --selftest        triage everything, check, capture, exit
    --clicks          press every button, filter, pick a row, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     triage and capture to <file>
}
{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _534_CitationCore,
  _534_CitationForm,
  NLPDemo.Kit;

var
  AppForm: TCitationForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 534 CitationAudit';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TCitationForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _534_CitationCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _534_CitationCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
