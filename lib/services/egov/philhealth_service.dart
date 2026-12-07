/// PhilHealth Premium Calculator and Coverage Service
/// Implements 2024 PhilHealth rates: 5% of monthly basic salary
/// Salary floor ₱10,000, ceiling ₱100,000.
/// Employee share: 2.5%, Employer share: 2.5%.
/// Effective rate per PhilHealth Circular 2023-0014 (Jan 2024).
class PhilHealthService {
  // 2024 PhilHealth contribution rate (effective Jan 2024)
  static const double contributionRate = 0.05; // 5%
  static const double maxContribution = 5000.0; // ₱5,000 (salary cap ₱100,000)
  static const double salaryCap = 100000.0; // ₱100,000 ceiling
  static const double salaryFloor = 10000.0; // ₱10,000 floor

  /// Calculate monthly PhilHealth premium based on monthly salary.
  /// Salary below ₱10,000 is treated as ₱10,000 (minimum contribution ₱500).
  /// Salary above ₱100,000 is capped at ₱100,000 (maximum contribution ₱5,000).
  static double calculateMonthlyPremium(double monthlySalary) {
    if (monthlySalary <= 0) return 0.0;
    // Apply floor and ceiling
    final double effectiveSalary = monthlySalary.clamp(salaryFloor, salaryCap);
    return effectiveSalary * contributionRate;
  }

  /// Get detailed premium breakdown based on employment type
  /// employmentType: 'employed', 'self-employed', or 'voluntary'
  static Map<String, dynamic> getPremiumBreakdown(
    double monthlySalary,
    String employmentType,
  ) {
    final double totalPremium = calculateMonthlyPremium(monthlySalary);
    final bool isMaxCap = monthlySalary >= salaryCap;

    double employeeShare = 0.0;
    double employerShare = 0.0;

    if (employmentType == 'employed') {
      // 50-50 split for employed
      employeeShare = totalPremium / 2;
      employerShare = totalPremium / 2;
    } else {
      // self-employed or voluntary pay 100%
      employeeShare = totalPremium;
      employerShare = 0.0;
    }

    return {
      'totalPremium': totalPremium,
      'employeeShare': employeeShare,
      'employerShare': employerShare,
      'isMaxCap': isMaxCap,
    };
  }

  /// Generate mock coverage information for demonstration
  /// In a real implementation, this would connect to PhilHealth API
  static Map<String, dynamic> generateMockCoverageInfo() {
    return {
      'isActive': true,
      'membershipType': 'Employed',
      'lastContribution': 'Oct 2026',
      'availableBenefits': [
        'Inpatient Care',
        'Outpatient Care',
        'Z Benefits',
        'Maternity Care',
      ],
    };
  }

  /// Get benefit descriptions for info buttons
  static Map<String, String> getBenefitDescriptions() {
    return {
      'Inpatient Care':
          'Coverage for hospital confinement including room and board, physician fees, diagnostic procedures, and medications. Case rates apply based on diagnosis.',
      'Outpatient Care':
          'Coverage for outpatient consultations, preventive services, diagnostic tests, and prescribed medications at accredited facilities.',
      'Z Benefits':
          'Special coverage for catastrophic illnesses including cancers, end-stage renal disease, and other life-threatening conditions requiring expensive treatment.',
      'Maternity Care':
          'Coverage for prenatal care, normal and caesarean deliveries, and newborn care packages for qualifying members.',
    };
  }
}
